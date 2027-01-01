from __future__ import annotations

import asyncio
import base64
import json
import math
import time
import urllib.parse
from typing import Any, Awaitable, Callable

import httpx

from .crypto import decrypt_response_body, sha1_hex, sha256_hex, sign_request
from .regions import RegionSpec, resolve_region
from .telemetry import decode_sample


class SaicError(RuntimeError):
    def __init__(self, message: str, *, auth_failed: bool = False) -> None:
        super().__init__(message)
        self.auth_failed = auth_failed


def _normalize_cfg_key(raw: Any) -> str:
    return "".join(ch for ch in str(raw or "").upper() if ch.isalnum())


def parse_vehicle_capabilities(item: dict[str, Any]) -> dict[str, Any]:
    props: dict[str, str] = {}
    for entry in (item.get("vehicleModelConfiguration") or []):
        if not isinstance(entry, dict):
            continue
        code = _normalize_cfg_key(entry.get("itemCode") or entry.get("code"))
        name = _normalize_cfg_key(entry.get("itemName") or entry.get("name"))
        val = entry.get("itemValue") if entry.get("itemValue") is not None else entry.get("value")
        val_str = str(val).strip().upper() if val is not None else ""
        if code:
            props[code] = val_str
        if name and name not in props:
            props[name] = val_str

    raw_json_str = item.get("modelConfigurationJsonStr")
    if isinstance(raw_json_str, str) and raw_json_str.strip():
        for part in raw_json_str.split(";"):
            fields: dict[str, str] = {}
            for pair in part.split(","):
                if ":" not in pair:
                    continue
                k, v = pair.split(":", 1)
                fields[k.strip().lower()] = v.strip()
            val_str = fields.get("value", "").upper()
            code = _normalize_cfg_key(fields.get("code"))
            name = _normalize_cfg_key(fields.get("name"))
            if code and code not in props:
                props[code] = val_str
            if name and name not in props:
                props[name] = val_str

    series = str(item.get("series") or "").strip().upper()
    model = str(item.get("modelName") or "").strip().upper()
    is_mg4 = series.startswith("EH32") or "MG4" in model

    s35 = props.get("S35")
    if s35 is None:
        s35 = props.get("SUNROOF")
    window = props.get("WINDOW")
    heated_seat = props.get("HEATEDSEAT")
    btype = props.get("BTYPE")

    sunroof: bool | None
    if s35 == "0" or (is_mg4 and s35 != "1"):
        sunroof = False
    elif s35 == "1":
        sunroof = True
    else:
        sunroof = None

    remote_windows: bool | None
    if is_mg4 or window == "0000":
        remote_windows = False
    elif window and window != "0000":
        remote_windows = True
    else:
        remote_windows = None

    front_heated_seats: bool | None
    if heated_seat in ("1", "2"):
        front_heated_seats = True
    elif heated_seat == "0":
        front_heated_seats = False
    else:
        front_heated_seats = None

    target_soc: bool | None
    if btype == "1":
        target_soc = True
    elif btype == "0":
        target_soc = False
    else:
        target_soc = None

    epb: bool | None = True if (is_mg4 or series.startswith(("AH4EM", "MZS3E", "EC32", "EP2", "ZS EV"))) else None

    keep_keys = ("S35", "HEATEDSEAT", "BTYPE", "WINDOW", "S61", "T11", "BATTERY")
    return {
        "sunroof": sunroof,
        "remoteWindows": remote_windows,
        "frontHeatedSeats": front_heated_seats,
        "rearHeatedSeats": False if is_mg4 else None,
        "targetSoc": target_soc,
        "epb": epb,
        "rawConfig": {k: props[k] for k in keep_keys if k in props},
    }


TokenCallback = Callable[[str, float], Awaitable[None] | None]


class SaicClient:
    def __init__(
        self,
        *,
        region: str | RegionSpec,
        username: str,
        password: str,
        username_is_email: bool = True,
        phone_country_code: str | None = None,
        token: str = "",
        on_token_updated: TokenCallback | None = None,
    ) -> None:
        spec = region if isinstance(region, RegionSpec) else resolve_region(region)
        self.base_uri = spec.base_uri if spec.base_uri.endswith("/") else f"{spec.base_uri}/"
        self.region_code = spec.region_code
        self.tenant_id = spec.tenant_id
        self.username = username
        self.password = password
        self.username_is_email = username_is_email
        self.phone_country_code = phone_country_code
        self.token = token
        self.on_token_updated = on_token_updated

    async def login(self) -> tuple[str, float]:
        if not self.username or not self.password:
            raise SaicError("iSmart kimlik bilgileri eksik.", auth_failed=True)
        now_sec = int(time.time())
        device_id = f"simulator{'*' * 45}{now_sec}###com.saicmotor.europecar"
        form: dict[str, str] = {
            "grant_type": "password",
            "password": sha1_hex(self.password),
            "scope": "all",
            "deviceId": device_id,
            "deviceType": "0",
            "language": "EN",
        }
        if self.username_is_email:
            form["loginType"] = "2"
            form["username"] = self.username.strip()
        else:
            digits = "".join(ch for ch in self.username if ch.isdigit()).lstrip("0")
            if len(digits) < 7 or not self.phone_country_code:
                raise SaicError("Telefon numarası veya ülke kodu eksik.", auth_failed=True)
            code_clean = "".join(ch for ch in self.phone_country_code if ch.isdigit() or ch == "+")
            form["loginType"] = "1"
            form["username"] = digits
            form["countryCode"] = code_clean if code_clean.startswith("+") else f"+{code_clean}"

        encoded_body = urllib.parse.urlencode(form)
        data_json, _ = await self._request(
            "POST",
            "/oauth/token",
            body=encoded_body,
            content_type="application/x-www-form-urlencoded",
            use_auth=False,
            extra_headers={"Authorization": "Basic c3dvcmQ6c3dvcmRfc2VjcmV0"},
        )
        data = data_json.get("data") if isinstance(data_json.get("data"), dict) else {}
        access_token = str(data.get("access_token") or "")
        if not access_token:
            raise SaicError(str(data_json.get("message") or "iSmart girişi reddedildi."), auth_failed=True)
        expires_in = float(data.get("expires_in") or 86400)
        expires_at_ms = time.time() * 1000.0 + max(60.0, expires_in) * 1000.0
        self.token = access_token
        if self.on_token_updated:
            res = self.on_token_updated(access_token, expires_at_ms)
            if asyncio.iscoroutine(res):
                await res
        return access_token, expires_at_ms

    async def list_vehicles(self) -> list[dict[str, Any]]:
        async def _call() -> list[dict[str, Any]]:
            body, _ = await self._request("GET", "/vehicle/list")
            code = int(body.get("code", -1)) if body.get("code") is not None else -1
            if code in (401, 403):
                raise SaicError("Oturum sona erdi.", auth_failed=True)
            if code != 0 or not isinstance(body.get("data"), dict):
                raise SaicError(str(body.get("message") or "Araç listesi alınamadı."))
            vin_list = body["data"].get("vinList") or []
            out: list[dict[str, Any]] = []
            for item in vin_list:
                vin = str(item.get("vin") or "").strip().upper()
                if not vin:
                    continue
                out.append(
                    {
                        "vin": vin,
                        "name": item.get("name"),
                        "brand": item.get("brandName"),
                        "model": item.get("modelName"),
                        "modelYear": item.get("modelYear"),
                        "colour": item.get("colorName"),
                        "series": item.get("series"),
                        "capabilities": parse_vehicle_capabilities(item),
                        "active": 1,
                    }
                )
            return out

        return await self._with_auth_retry(_call)

    async def fetch_status_and_charging(self, vin: str) -> dict[str, Any]:
        async def _call() -> dict[str, Any]:
            vin_hash = sha256_hex(vin)
            try:
                status_data = await self._get_with_event_id(
                    f"/vehicle/status?vin={vin_hash}&vehStatusReqType=2", max_attempts=2
                )
                source = "live"
            except SaicError as err:
                if err.auth_failed:
                    raise
                status_data = await self._get_cached(f"/vehicle/status/cache?vin={vin_hash}&vehStatusReqType=2")
                source = "cached"
            try:
                charging_data = await self._get_with_event_id(
                    f"/vehicle/charging/mgmtData?vin={vin_hash}", max_attempts=2
                )
            except SaicError:
                charging_data = {}
            return decode_sample(vin=vin, status=status_data, charging=charging_data, source=source)

        return await self._with_auth_retry(_call)

    async def get_charging_settings(self, vin: str) -> dict[str, Any]:
        async def _call() -> dict[str, Any]:
            vin_hash = sha256_hex(vin)
            return await self._post_json_with_event_id(
                "/vehicle/charging/setting",
                {
                    "onBdChrgTrgtSOCReq": 0,
                    "altngChrgCrntReq": 0,
                    "tboxV2XSpSOCReq": 0,
                    "vin": vin_hash,
                },
            )

        return await self._with_auth_retry(_call)

    async def execute_command(self, vin: str, command: str, extra: dict[str, Any] | None = None) -> str:
        params_in = extra or {}

        async def _call() -> str:
            vin_hash = sha256_hex(vin)
            if command == "lock":
                await self._send_control(vin_hash, "1", None)
                return "Kilitleme komutu gönderildi."
            if command == "unlock":
                await self._send_control(vin_hash, "2", [(4, [0]), (5, [0]), (6, [0]), (7, [3]), (0xFF, [0, 0, 0, 0])])
                return "Kilit açma komutu gönderildi."
            if command == "tailgate":
                await self._send_control(vin_hash, "2", [(4, [0]), (5, [0]), (6, [0]), (7, [2]), (0xFF, [0, 0, 0, 0])])
                return "Bagaj kilidi açma komutu gönderildi."
            if command == "climate_on":
                raw_temp = params_in.get("temperature")
                try:
                    parsed_temp = (
                        22.0
                        if raw_temp is None or isinstance(raw_temp, bool) or str(raw_temp).strip() == ""
                        else float(raw_temp)
                    )
                    if not math.isfinite(parsed_temp):
                        parsed_temp = 22.0
                except (TypeError, ValueError, OverflowError):
                    parsed_temp = 22.0
                temp = int(round(parsed_temp))
                clamped = min(33, max(17, temp))
                await self._send_control(vin_hash, "6", [(19, [2]), (20, [clamped - 14]), (22, [1]), (0xFF, [0, 0, 0, 0])])
                return f"Klima açma komutu gönderildi ({clamped} °C)."
            if command == "climate_off":
                await self._send_control(vin_hash, "6", [(19, [0]), (20, [0]), (22, [0]), (0xFF, [0, 0, 0, 0])])
                return "Klima kapatma komutu gönderildi."
            if command == "defrost":
                await self._send_control(vin_hash, "6", [(19, [5]), (20, [8]), (22, [1]), (0xFF, [0, 0, 0, 0])])
                return "Ön cam çözme komutu gönderildi."
            def _safe_int(raw_val: Any, default: int = 0) -> int:
                if raw_val is None or isinstance(raw_val, str) and raw_val.strip() == "":
                    return default
                if isinstance(raw_val, bool):
                    return 1 if raw_val else 0
                try:
                    f_val = float(raw_val)
                    if not math.isfinite(f_val):
                        return default
                    return int(round(f_val))
                except (TypeError, ValueError, OverflowError):
                    return default

            if command == "heated_seats":
                left = min(3, max(0, _safe_int(params_in.get("seatLeft"), 0)))
                right = min(3, max(0, _safe_int(params_in.get("seatRight"), 0)))
                await self._send_control(vin_hash, "5", [(17, [left]), (18, [right]), (0xFF, [0, 0, 0, 0])])
                return f"Koltuk ısıtma gönderildi (sol {left}, sağ {right})."
            if command == "heated_seats_rear":
                left = 3 if _safe_int(params_in.get("seatLeft"), 0) > 0 else 0
                right = 3 if _safe_int(params_in.get("seatRight"), 0) > 0 else 0
                await self._send_control(vin_hash, "5", [(25, [left])])
                await self._send_control(vin_hash, "5", [(26, [right])])
                return "Arka koltuk ısıtma komutu gönderildi."
            if command == "steering_wheel_heat":
                raw_sw = params_in.get("steeringHeat")
                if raw_sw is None or str(raw_sw).strip() == "":
                    raw_sw = params_in.get("seatLeft")
                on = 1 if _safe_int(raw_sw, 0) > 0 else 0
                await self._send_control(vin_hash, "8", [(24, [on])])
                return "Direksiyon ısıtma açma komutu gönderildi." if on else "Direksiyon ısıtma kapatma komutu gönderildi."
            if command in ("windows_close", "windows_ventilate", "windows_open"):
                act = 0 if command == "windows_close" else (1 if command == "windows_ventilate" else 2)
                await self._send_control(vin_hash, "3", [(8, [0]), (9, [1]), (10, [1]), (11, [1]), (12, [1]), (13, [act])])
                return (
                    "Camları kapatma komutu gönderildi."
                    if act == 0
                    else ("Camları havalandırma komutu gönderildi." if act == 1 else "Camları açma komutu gönderildi.")
                )
            if command == "find_car":
                await self._send_control(vin_hash, "0", [(1, [1]), (2, [1]), (3, [1]), (0xFF, [0, 0, 0, 0])])
                return "Korna ve far komutu gönderildi."
            if command in ("charge_start", "charge_stop"):
                await self._post_json_with_event_id(
                    "/vehicle/charging/control",
                    {
                        "chrgCtrlReq": 2 if command == "charge_stop" else 1,
                        "tboxV2XReq": 0,
                        "tboxEleccLckCtrlReq": 0,
                        "vin": vin_hash,
                    },
                )
                return "Şarj başlatma komutu gönderildi." if command == "charge_start" else "Şarj durdurma komutu gönderildi."
            if command == "target_soc":
                target = _safe_int(params_in.get("targetSoc"), 80)
                soc_map = {40: 1, 50: 2, 60: 3, 70: 4, 80: 5, 90: 6, 100: 7}
                code = soc_map.get(target)
                if not code:
                    raise SaicError("Hedef SOC 40–100 arasında 10'un katı olmalı.")
                amp_map = {6: 1, 8: 2, 16: 3, 0: 4}
                current_code = 0
                raw_amps = params_in.get("currentLimitA")
                if raw_amps is not None and str(raw_amps).strip() != "":
                    parsed_amps = _safe_int(raw_amps, -1)
                    current_code = amp_map.get(parsed_amps, 0)
                await self._post_json_with_event_id(
                    "/vehicle/charging/setting",
                    {
                        "onBdChrgTrgtSOCReq": code,
                        "altngChrgCrntReq": current_code,
                        "tboxV2XSpSOCReq": 0,
                        "vin": vin_hash,
                    },
                )
                return f"Hedef şarj sınırı %{target} olarak gönderildi."
            if command == "charge_current":
                amps = _safe_int(params_in.get("currentLimitA"), 0)
                amp_map = {6: 1, 8: 2, 16: 3, 0: 4}
                code = amp_map.get(amps)
                if not code:
                    raise SaicError("Şarj akımı 6, 8, 16 A veya maksimum olmalı.")
                soc_map = {40: 1, 50: 2, 60: 3, 70: 4, 80: 5, 90: 6, 100: 7}
                target_code = 0
                raw_soc = params_in.get("targetSoc")
                if raw_soc is not None and str(raw_soc).strip() != "":
                    try:
                        f_soc = float(raw_soc)
                        if math.isfinite(f_soc):
                            rounded_soc = int(round(f_soc / 10.0) * 10)
                            target_code = soc_map.get(rounded_soc, 0)
                    except (TypeError, ValueError, OverflowError):
                        target_code = 0
                if target_code == 0:
                    try:
                        cur_settings = await self.get_charging_settings(vin)
                        raw_cmd = cur_settings.get("bmsOnBdChrgTrgtSOCDspCmd")
                        if raw_cmd is None and isinstance(cur_settings.get("chrgMgmtData"), dict):
                            raw_cmd = cur_settings["chrgMgmtData"].get("bmsOnBdChrgTrgtSOCDspCmd")
                        if raw_cmd is not None:
                            parsed_cmd = int(round(float(raw_cmd)))
                            if 1 <= parsed_cmd <= 7:
                                target_code = parsed_cmd
                    except (SaicError, TypeError, ValueError):
                        target_code = 0
                await self._post_json_with_event_id(
                    "/vehicle/charging/setting",
                    {
                        "onBdChrgTrgtSOCReq": target_code,
                        "altngChrgCrntReq": code,
                        "tboxV2XSpSOCReq": 0,
                        "vin": vin_hash,
                    },
                )
                return f"Şarj akımı {'Maksimum' if amps == 0 else f'{amps} A'} olarak gönderildi."
            if command in ("battery_heat_on", "battery_heat_off"):
                enable = command == "battery_heat_on"
                await self._post_json_with_event_id(
                    "/vehicle/charging/ptcHeat",
                    {"ptcHeatReq": 1 if enable else 2, "vin": vin_hash},
                )
                return "Pil ısıtma açma komutu gönderildi." if enable else "Pil ısıtma kapatma komutu gönderildi."
            raise SaicError(f"Desteklenmeyen komut: {command}")

        return await self._with_auth_retry(_call)

    async def _with_auth_retry(self, fn: Callable[[], Awaitable[Any]]) -> Any:
        if not self.token:
            await self.login()
        try:
            return await fn()
        except SaicError as err:
            if not err.auth_failed:
                raise
            await self.login()
            return await fn()

    async def _send_control(
        self, vin_hash: str, rvc_req_type: str, params: list[tuple[int, list[int]]] | None
    ) -> dict[str, Any]:
        payload: dict[str, Any] = {"rvcReqType": rvc_req_type, "vin": vin_hash}
        if params is None:
            payload["rvcParams"] = None
        else:
            payload["rvcParams"] = [
                {"paramId": pid, "paramValue": base64.b64encode(bytes(vals)).decode("ascii")}
                for pid, vals in params
            ]
        return await self._post_json_with_event_id("/vehicle/control", payload)

    async def _get_cached(self, path: str) -> dict[str, Any]:
        body, _ = await self._request("GET", path)
        code = int(body.get("code", -1)) if body.get("code") is not None else -1
        if code in (401, 403):
            raise SaicError("Oturum sona erdi.", auth_failed=True)
        if code != 0 or not isinstance(body.get("data"), dict):
            raise SaicError(str(body.get("message") or "Önbellek okunamadı."))
        return body["data"]

    async def _get_with_event_id(self, path: str, max_attempts: int = 2) -> dict[str, Any]:
        event_id: str | None = None
        for attempt in range(max(1, max_attempts)):
            body, headers = await self._request("GET", path, event_id=event_id)
            code = int(body.get("code", -1)) if body.get("code") is not None else -1
            if code in (401, 403):
                raise SaicError("Oturum sona erdi.", auth_failed=True)
            if code == 0 and isinstance(body.get("data"), dict):
                return body["data"]
            next_id = headers.get("event-id")
            if next_id:
                event_id = next_id
                if attempt + 1 < max_attempts:
                    await asyncio.sleep(2.2)
                continue
            raise SaicError(str(body.get("message") or "SAIC yanıt vermedi."))
        raise SaicError("Araç durumu zaman aşımına uğradı.")

    async def _post_json_with_event_id(self, path: str, payload: dict[str, Any]) -> dict[str, Any]:
        body_str = json.dumps(payload, separators=(",", ":"))
        first_body, first_headers = await self._request("POST", path, body=body_str, event_id="0")
        first_code = int(first_body.get("code", -1)) if first_body.get("code") is not None else -1
        if first_code in (401, 403):
            raise SaicError("Oturum sona erdi.", auth_failed=True)
        if first_code == 0 and isinstance(first_body.get("data"), dict):
            self._assert_accepted(first_body["data"])
            return first_body["data"]
        event_id = first_headers.get("event-id")
        if not event_id:
            if first_code == 0:
                return {}
            raise SaicError(str(first_body.get("message") or "Komut reddedildi."))

        deadline = time.monotonic() + 18.0
        while time.monotonic() < deadline:
            await asyncio.sleep(1.0)
            polled_body, polled_headers = await self._request("POST", path, body=body_str, event_id=event_id)
            code = int(polled_body.get("code", -1)) if polled_body.get("code") is not None else -1
            msg = str(polled_body.get("message") or "")
            if code in (401, 403):
                raise SaicError(msg or "Oturum sona erdi.", auth_failed=True)
            if code in (2, 3, 7, 429):
                raise SaicError(msg or f"Komut reddedildi (kod {code}).")
            if code == 0 and isinstance(polled_body.get("data"), dict):
                self._assert_accepted(polled_body["data"])
                return polled_body["data"]
            next_id = polled_headers.get("event-id")
            if next_id:
                event_id = next_id
        raise SaicError("Komut SAIC tarafından alındı; araç yanıtı bekleniyor.")

    @staticmethod
    def _assert_accepted(data: dict[str, Any]) -> None:
        failure = data.get("failureType")
        if isinstance(failure, (int, float)) and failure != 0:
            raise SaicError(f"Araç komutu reddetti (failureType {int(failure)}).")

    async def _request(
        self,
        method: str,
        path: str,
        *,
        body: str = "",
        content_type: str | None = None,
        use_auth: bool = True,
        event_id: str | None = None,
        extra_headers: dict[str, str] | None = None,
    ) -> tuple[dict[str, Any], dict[str, str]]:
        full_url = self.base_uri + path.lstrip("/")
        signed = sign_request(
            url=full_url,
            base_uri=self.base_uri,
            region=self.region_code,
            tenant_id=self.tenant_id,
            token=self.token if use_auth else "",
            content_type=content_type,
            body=body,
        )
        headers = dict(signed.headers)
        if extra_headers:
            headers.update(extra_headers)
        if event_id is not None:
            headers["event-id"] = event_id

        try:
            async with httpx.AsyncClient(timeout=httpx.Timeout(22.0, connect=15.0)) as client:
                resp = await client.request(
                    method,
                    full_url,
                    headers=headers,
                    content=signed.body.encode("utf-8") if method != "GET" else None,
                )
        except httpx.HTTPError as exc:
            raise SaicError(f"SAIC sunucusuna ulaşılamadı: {exc}") from exc

        lower_headers = {k.lower(): v for k, v in resp.headers.items()}
        if resp.status_code in (401, 403):
            raise SaicError("Oturum sona erdi.", auth_failed=True)
        plain = decrypt_response_body(resp.text, lower_headers)
        try:
            parsed = json.loads(plain) if plain else {}
        except json.JSONDecodeError:
            parsed = {}
        if not isinstance(parsed, dict):
            parsed = {}
        return parsed, lower_headers
