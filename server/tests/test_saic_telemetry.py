from __future__ import annotations

import asyncio
import sys
from pathlib import Path
from typing import Any

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "server"))

from app.saic.client import SaicClient  # noqa: E402
from app.saic.crypto import sha256_hex  # noqa: E402
from app.saic.telemetry import decode_sample  # noqa: E402

VIN = "LSJWH409XPN555555"


@pytest.mark.parametrize(
    "raw,expected",
    [
        (0, 0),
        (1, 1),
        (0.0, 0),
        (1.0, 1),
        ("0", 0),
        ("1", 1),
        (2, None),
        (3, None),
        (15, None),
        (255, None),
        (-128, None),
        (-1, None),
        (0.5, None),
        (1.5, None),
        ("2", None),
        (True, None),
        (False, None),
        (None, None),
    ],
)
def test_decode_sample_strict_binary_sentinels(raw: Any, expected: int | None) -> None:
    status = {
        "basicVehicleStatus": {
            "driverDoor": raw,
            "passengerDoor": raw,
            "rearLeftDoor": raw,
            "rearRightDoor": raw,
            "driverWindow": raw,
            "passengerWindow": raw,
            "rearLeftWindow": raw,
            "rearRightWindow": raw,
            "bonnetStatus": raw,
            "bootStatus": raw,
            "sunroofStatus": raw,
            "handBrake": raw,
            "engineStatus": raw,
            "steeringHeatLevel": raw,
            "lockStatus": raw,
        }
    }
    charging = {"rvsChargeStatus": {"chargingGunState": raw}}

    sample = decode_sample(vin=VIN, status=status, charging=charging, source="live", ts_ms=1_760_000_000_000.0)

    for key in ("bonnetOpen", "bootOpen", "sunroofOpen", "handbrake", "gunConnected", "engineOn", "steeringHeat", "locked"):
        assert sample[key] is expected, f"{key} for raw={raw!r} expected {expected!r}, got {sample[key]!r}"

    if expected is None:
        assert sample["doorsOpen"] is None
        assert sample["doorsOpenMask"] is None
        assert sample["windowsOpen"] is None
        assert sample["windowsOpenMask"] is None
    elif expected == 0:
        assert sample["doorsOpen"] == 0
        assert sample["doorsOpenMask"] == 0
        assert sample["windowsOpen"] == 0
        assert sample["windowsOpenMask"] == 0
    else:
        assert sample["doorsOpen"] == 4
        assert sample["doorsOpenMask"] == 15
        assert sample["windowsOpen"] == 4
        assert sample["windowsOpenMask"] == 15


def test_decode_sample_mixed_doors_and_windows() -> None:
    status = {
        "basicVehicleStatus": {
            "driverDoor": 1,
            "passengerDoor": 15,
            "rearLeftDoor": 0,
            "rearRightDoor": 2,
            "driverWindow": 0,
            "passengerWindow": 3,
            "rearLeftWindow": None,
            "rearRightWindow": 255,
        }
    }
    sample = decode_sample(vin=VIN, status=status, charging={}, source="live", ts_ms=1_760_000_000_000.0)
    assert sample["doorsOpen"] == 1
    assert sample["doorsOpenMask"] == 1
    assert sample["windowsOpen"] == 0
    assert sample["windowsOpenMask"] == 0


@pytest.mark.parametrize(
    "raw,expected",
    [
        (0, 0),
        (1, 1),
        (2, 1),
        (3, 1),
        (4, 1),
        (5, 1),
        (-128, None),
        (-1, None),
        (15, None),
        (255, None),
        (6, None),
        (None, None),
    ],
)
def test_decode_sample_climate_active_codes_and_sentinels(raw: Any, expected: int | None) -> None:
    status = {"basicVehicleStatus": {"remoteClimateStatus": raw}}
    sample = decode_sample(vin=VIN, status=status, charging={}, source="live", ts_ms=1_760_000_000_000.0)
    assert sample["climateOn"] is expected


def test_decode_sample_cached_source_masks_body_fields() -> None:
    status = {
        "basicVehicleStatus": {
            "driverDoor": 1,
            "passengerDoor": 0,
            "driverWindow": 1,
            "bonnetStatus": 1,
            "bootStatus": 1,
            "sunroofStatus": 1,
            "handBrake": 1,
            "lockStatus": 1,
            "exteriorTemperature": 15,
            "frontLeftTyrePressure": 60,
            "remoteClimateStatus": 2,
            "steeringHeatLevel": 1,
        }
    }
    charging = {"chrgMgmtData": {"bmsPackSOCDsp": 720}}
    sample = decode_sample(vin=VIN, status=status, charging=charging, source="cached", ts_ms=1_760_000_000_000.0)

    for key in ("doorsOpen", "windowsOpen", "doorsOpenMask", "windowsOpenMask", "bonnetOpen", "bootOpen", "sunroofOpen", "handbrake"):
        assert sample[key] is None, f"{key} must be None when source=='cached'"

    assert sample["locked"] == 1
    assert sample["soc"] == 72.0
    assert sample["extTempC"] == 15.0
    assert sample["tyreFlBar"] == 2.4
    assert sample["climateOn"] == 1
    assert sample["steeringHeat"] == 1


def test_decode_sample_cached_source_preserves_explicit_closed_body_fields() -> None:
    status = {
        "basicVehicleStatus": {
            "driverDoor": 0,
            "passengerDoor": 0,
            "rearLeftDoor": 0,
            "rearRightDoor": 0,
            "driverWindow": 0,
            "passengerWindow": 0,
            "rearLeftWindow": 0,
            "rearRightWindow": 0,
            "bonnetStatus": 0,
            "bootStatus": 0,
            "sunroofStatus": 0,
            "handBrake": 0,
            "lockStatus": 1,
        }
    }
    sample = decode_sample(vin=VIN, status=status, charging={}, source="cached", ts_ms=1_760_000_000_000.0)
    assert sample["doorsOpen"] == 0
    assert sample["doorsOpenMask"] == 0
    assert sample["windowsOpen"] == 0
    assert sample["windowsOpenMask"] == 0
    assert sample["bonnetOpen"] == 0
    assert sample["bootOpen"] == 0
    assert sample["sunroofOpen"] == 0
    assert sample["handbrake"] is None
    assert sample["locked"] == 1


def test_decode_sample_preserves_valid_temps_seats_tyres_and_enums() -> None:
    status = {
        "basicVehicleStatus": {
            "exteriorTemperature": 2,
            "interiorTemperature": 15,
            "frontLeftSeatHeatLevel": 2,
            "frontRightSeatHeatLevel": 3,
            "frontLeftTyrePressure": 62,
            "frontRightTyrePressure": 61,
            "rearLeftTyrePressure": 59,
            "rearRightTyrePressure": 60,
            "powerMode": 2,
        }
    }
    charging = {"chrgMgmtData": {"bmsAltngChrgCrntDspCmd": 3}}
    sample = decode_sample(vin=VIN, status=status, charging=charging, source="live", ts_ms=1_760_000_000_000.0)

    assert sample["extTempC"] == 2.0
    assert sample["intTempC"] == 15.0
    assert sample["seatHeatLeft"] == 2
    assert sample["seatHeatRight"] == 3
    assert sample["tyreFlBar"] == 2.48
    assert sample["tyreFrBar"] == 2.44
    assert sample["tyreRlBar"] == 2.36
    assert sample["tyreRrBar"] == 2.4
    assert sample["powerMode"] == 2
    assert sample["chargeCurrentLimitA"] == 16


@pytest.mark.parametrize(
    "payload,expected_on",
    [
        ({"steeringHeat": 1}, 1),
        ({"steeringHeat": 0}, 0),
        ({"seatLeft": 1}, 1),
        ({"seatLeft": 0}, 0),
    ],
)
def test_steering_wheel_heat_command_payload(
    monkeypatch: pytest.MonkeyPatch,
    payload: dict[str, Any],
    expected_on: int,
) -> None:
    client = SaicClient(region="TR", username="user@example.com", password="pw", token="fake-token")
    calls: list[tuple[str, str, list[tuple[int, list[int]]] | None]] = []

    async def fake_send_control(
        vin_hash: str,
        req_type: str,
        params: list[tuple[int, list[int]]] | None,
    ) -> None:
        calls.append((vin_hash, req_type, params))

    monkeypatch.setattr(client, "_send_control", fake_send_control)
    msg = asyncio.run(client.execute_command(VIN, "steering_wheel_heat", payload))

    assert calls == [(sha256_hex(VIN), "8", [(24, [expected_on])])]
    assert "Direksiyon" in msg


def test_parse_vehicle_capabilities_mg4_luxury_2023() -> None:
    from app.saic.client import parse_vehicle_capabilities

    caps = parse_vehicle_capabilities(
        {
            "series": "EH32",
            "modelName": "MG4 Luxury",
            "vehicleModelConfiguration": [
                {"itemCode": "S35", "itemValue": "0"},
                {"itemCode": "HeatedSeat", "itemValue": "2"},
                {"itemCode": "BType", "itemValue": "1"},
                {"itemCode": "WINDOW", "itemValue": "0000"},
            ],
        }
    )
    assert caps["sunroof"] is False
    assert caps["remoteWindows"] is False
    assert caps["frontHeatedSeats"] is True
    assert caps["rearHeatedSeats"] is False
    assert caps["targetSoc"] is True
    assert caps["epb"] is True


def test_charge_current_and_target_soc_preserve_paired_setting(monkeypatch: pytest.MonkeyPatch) -> None:
    client = SaicClient(region="TR", username="user@example.com", password="pw", token="fake-token")
    posted: list[tuple[str, dict[str, Any]]] = []

    async def fake_post(path: str, payload: dict[str, Any]) -> dict[str, Any]:
        posted.append((path, payload))
        return {}

    async def fake_get_settings(vin: str) -> dict[str, Any]:
        return {"bmsOnBdChrgTrgtSOCDspCmd": 5}  # 80%

    monkeypatch.setattr(client, "_post_json_with_event_id", fake_post)
    monkeypatch.setattr(client, "get_charging_settings", fake_get_settings)

    # Explicit targetSoc preserved
    asyncio.run(client.execute_command(VIN, "charge_current", {"currentLimitA": 8, "targetSoc": 90}))
    assert posted[-1][1]["altngChrgCrntReq"] == 2
    assert posted[-1][1]["onBdChrgTrgtSOCReq"] == 6

    # Missing targetSoc falls back to get_charging_settings -> code 5
    asyncio.run(client.execute_command(VIN, "charge_current", {"currentLimitA": 16}))
    assert posted[-1][1]["altngChrgCrntReq"] == 3
    assert posted[-1][1]["onBdChrgTrgtSOCReq"] == 5

    # target_soc preserves explicit currentLimitA
    asyncio.run(client.execute_command(VIN, "target_soc", {"targetSoc": 80, "currentLimitA": 6}))
    assert posted[-1][1]["onBdChrgTrgtSOCReq"] == 5
    assert posted[-1][1]["altngChrgCrntReq"] == 1

