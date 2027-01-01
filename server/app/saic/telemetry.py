from __future__ import annotations

import math
import time
from typing import Any


def _num(val: Any) -> float | None:
    if isinstance(val, bool):
        return None
    if isinstance(val, (int, float)):
        f = float(val)
        return f if math.isfinite(f) else None
    if isinstance(val, str):
        try:
            f = float(val.strip())
            return f if math.isfinite(f) else None
        except ValueError:
            return None
    return None


def _is_no_value(d: float | None) -> bool:
    return d is None or d in (-128.0, -1.0, 255.0)


def _strict_flag(d: float | None) -> int | None:
    if d is None or not math.isfinite(d):
        return None
    if d == 1.0:
        return 1
    if d == 0.0:
        return 0
    return None


def _climate_flag(d: float | None) -> int | None:
    # SAIC remoteClimateStatus uses 0=off and active modes 1..5 (e.g. 1=fan, 2/3=AC, 5=defrost).
    if d is None or not math.isfinite(d) or d in (-128.0, -1.0, 15.0, 255.0):
        return None
    if d == 0.0:
        return 0
    if d in (1.0, 2.0, 3.0, 4.0, 5.0):
        return 1
    return None


def _temp_val(d: float | None) -> float | None:
    if _is_no_value(d):
        return None
    assert d is not None
    if d < -60.0 or d > 100.0:
        return None
    return round(d, 1)


def _tyre_bar(d: float | None) -> float | None:
    if _is_no_value(d):
        return None
    assert d is not None
    if d <= 0:
        return None
    bar = round(d * 0.04, 2)
    return bar if bar <= 6.0 else None


def is_valid_coordinate(lat: float | None, lon: float | None) -> bool:
    if lat is None or lon is None or not math.isfinite(lat) or not math.isfinite(lon):
        return False
    if abs(lat) > 90.0 or abs(lon) > 180.0:
        return False
    if abs(lat) < 0.0001 and abs(lon) < 0.0001:
        return False
    return True


def decode_gps(status: dict[str, Any]) -> tuple[float | None, float | None, float | None, float | None]:
    gps = status.get("gpsPosition") if isinstance(status.get("gpsPosition"), dict) else {}
    way = gps.get("wayPoint") if isinstance(gps.get("wayPoint"), dict) else {}
    pos = way.get("position") if isinstance(way.get("position"), dict) else {}
    raw_lat = _num(pos.get("latitude"))
    raw_lon = _num(pos.get("longitude"))
    lat = raw_lat / 1_000_000.0 if raw_lat is not None else None
    lon = raw_lon / 1_000_000.0 if raw_lon is not None else None
    valid = is_valid_coordinate(lat, lon)

    raw_speed = _num(way.get("speed"))
    speed = round(raw_speed) / 10.0 if raw_speed is not None and 0 <= raw_speed <= 3000 else None
    raw_heading = _num(way.get("heading"))
    heading = raw_heading if raw_heading is not None and 0 <= raw_heading <= 360 else None
    return (lat if valid else None, lon if valid else None, speed, heading)


def decode_sample(
    *,
    vin: str,
    status: dict[str, Any],
    charging: dict[str, Any],
    source: str = "live",
    ts_ms: float | None = None,
) -> dict[str, Any]:
    basic = status.get("basicVehicleStatus") if isinstance(status.get("basicVehicleStatus"), dict) else {}
    chrg = charging.get("chrgMgmtData") if isinstance(charging.get("chrgMgmtData"), dict) else {}
    rvs = charging.get("rvsChargeStatus") if isinstance(charging.get("rvsChargeStatus"), dict) else {}

    soc: float | None = None
    raw_soc = _num(chrg.get("bmsPackSOCDsp"))
    if raw_soc is not None and 0 <= raw_soc < 1010:
        soc = min(100.0, round(raw_soc * 0.1, 1))
    else:
        ext1 = _num(basic.get("extendedData1"))
        if ext1 is not None and ext1 not in (-128.0, -1.0) and 0 <= ext1 <= 100:
            soc = ext1

    soc_cap = soc * 8.0 + 100.0 if soc is not None else None

    def plausible_range(km: float) -> bool:
        return 0 < km <= 1000 and (soc_cap is None or km <= soc_cap)

    range_km: float | None = None
    candidates = [_num(rvs.get("fuelRangeElec")), _num(basic.get("fuelRangeElec"))]
    for raw in candidates:
        if raw is not None and raw > 0 and raw != 65535:
            km = round(raw * 0.1, 1)
            if plausible_range(km):
                range_km = km
                break
    if range_km is None:
        imcu = _num(chrg.get("imcuVehElecRng"))
        if imcu is not None and imcu > 0 and imcu != 65535 and plausible_range(imcu):
            range_km = imcu
    if range_km is None:
        dsp = _num(basic.get("vehElecRngDsp"))
        if dsp is not None and dsp > 0 and dsp != 65535:
            km = round(dsp * 0.1, 1)
            if plausible_range(km):
                range_km = km
    if range_km is None:
        for raw in candidates:
            if raw is not None and raw > 0 and raw != 65535:
                range_km = round(raw * 0.1, 1)
                break

    raw_chrg_state = _num(chrg.get("bmsChrgSts"))
    eff_chrg_state = _num(basic.get("extendedData2")) if (raw_chrg_state is None or raw_chrg_state == -128) else raw_chrg_state
    charge_code = int(round(eff_chrg_state)) if eff_chrg_state is not None else None
    is_dc = charge_code in (10, 11, 12)
    charging_flag: int | None = None
    if charge_code is not None and charge_code != -128:
        charging_flag = 1 if charge_code in (1, 3, 10, 12) else 0

    gun_connected = _strict_flag(_num(rvs.get("chargingGunState")))

    voltage_v = current_a = power_kw = None
    raw_v = _num(chrg.get("bmsPackVol"))
    raw_i = _num(chrg.get("bmsPackCrnt"))
    if raw_v is not None and 0 < raw_v < 4000 and raw_i is not None and 0 < raw_i < 65000:
        v = round(raw_v * 0.25, 1)
        amps = round(1000.0 - raw_i * 0.05, 1)
        if abs(amps) <= 700:
            voltage_v = v
            current_a = amps
            power_kw = round((v * amps) / 1000.0, 3)

    rem_raw = _num(chrg.get("chrgngRmnngTime"))
    remaining_min = rem_raw if rem_raw is not None and 0 < rem_raw < 1023 else None

    target_soc = None
    tsoc_raw = _num(chrg.get("bmsOnBdChrgTrgtSOCDspCmd"))
    if tsoc_raw is not None:
        code = int(round(tsoc_raw))
        if 1 <= code <= 7:
            target_soc = float(30 + code * 10)

    odometer_km = None
    raw_mileage = _num(basic.get("mileage"))
    if raw_mileage is not None and raw_mileage > 0 and raw_mileage != 65535:
        odometer_km = round(raw_mileage * 0.1, 1)
    else:
        rvs_mileage = _num(rvs.get("mileage"))
        if rvs_mileage is not None and rvs_mileage > 0:
            odometer_km = round(rvs_mileage * 0.1, 1)

    aux_v = None
    raw_aux = _num(basic.get("batteryVoltage"))
    if raw_aux is not None and raw_aux > 0 and not _is_no_value(raw_aux):
        v = round(raw_aux * 0.1, 1)
        if 5 <= v <= 20:
            aux_v = v

    doors = [
        (1, _strict_flag(_num(basic.get("driverDoor")))),
        (2, _strict_flag(_num(basic.get("passengerDoor")))),
        (4, _strict_flag(_num(basic.get("rearLeftDoor")))),
        (8, _strict_flag(_num(basic.get("rearRightDoor")))),
    ]
    known_doors = [(bit, val) for bit, val in doors if val is not None]
    doors_open = sum(val for _, val in known_doors) if known_doors else None
    doors_mask = sum(bit for bit, val in known_doors if val == 1) if known_doors else None

    windows = [
        (1, _strict_flag(_num(basic.get("driverWindow")))),
        (2, _strict_flag(_num(basic.get("passengerWindow")))),
        (4, _strict_flag(_num(basic.get("rearLeftWindow")))),
        (8, _strict_flag(_num(basic.get("rearRightWindow")))),
    ]
    known_wins = [(bit, val) for bit, val in windows if val is not None]
    windows_open = sum(val for _, val in known_wins) if known_wins else None
    windows_mask = sum(bit for bit, val in known_wins if val == 1) if known_wins else None

    seat_l_raw = _num(basic.get("frontLeftSeatHeatLevel"))
    seat_r_raw = _num(basic.get("frontRightSeatHeatLevel"))
    seat_l = int(round(seat_l_raw)) if seat_l_raw is not None and not _is_no_value(seat_l_raw) and 0 <= seat_l_raw <= 3 else None
    seat_r = int(round(seat_r_raw)) if seat_r_raw is not None and not _is_no_value(seat_r_raw) and 0 <= seat_r_raw <= 3 else None

    ac_v = ac_a = req_a = None
    raw_ac_v = _num(chrg.get("onBdChrgrAltrCrntInptVol"))
    if raw_ac_v is not None and raw_ac_v > 0:
        v = round(raw_ac_v * 2.0, 1)
        if 0 < v < 400:
            ac_v = v
    raw_ac_a = _num(chrg.get("onBdChrgrAltrCrntInptCrnt"))
    if raw_ac_a is not None and raw_ac_a > 0:
        a = round(raw_ac_a * 0.2, 1)
        if 0 < a < 200:
            ac_a = a
    raw_req_i = _num(chrg.get("bmsChrgOtptCrntReq"))
    if raw_req_i is not None and 0 < raw_req_i < 1023:
        req_a = round(raw_req_i * (0.5 if is_dc else 0.1), 1)

    limit_map = {1: 6, 2: 8, 3: 16, 4: 0}
    raw_lim = _num(chrg.get("bmsAltngChrgCrntDspCmd"))
    charge_limit_a = limit_map.get(int(round(raw_lim))) if raw_lim is not None and not _is_no_value(raw_lim) else None

    heat_raw = _num(chrg.get("bmsPTCHeatReqDspCmd"))
    battery_heat = 1 if heat_raw == 1 else (0 if heat_raw == 2 else None)

    dur_raw = _num(rvs.get("chargingDuration"))
    charging_duration_min = round(dur_raw / 60.0) if dur_raw is not None and 0 <= dur_raw / 60.0 <= 10080 else None

    ms_raw = _num(rvs.get("mileageSinceLastCharge"))
    mileage_since_charge = round(ms_raw * 0.1, 1) if ms_raw is not None and 0 <= ms_raw * 0.1 <= 5000 else None

    pw_raw = _num(rvs.get("powerUsageSinceLastCharge"))
    energy_since_charge = round(pw_raw * 0.1, 2) if pw_raw is not None and pw_raw >= 0 else None

    cap_raw = _num(rvs.get("totalBatteryCapacity"))
    battery_cap = round(cap_raw) / 10.0 if cap_raw is not None and 100 <= cap_raw <= 1500 else None

    jid_raw = _num(basic.get("currentJourneyId"))
    jdist_raw = _num(basic.get("currentJourneyDistance"))

    lat, lon, speed_kmh, heading = decode_gps(status)
    pm_raw = _num(basic.get("powerMode"))
    cached = source == "cached"
    bonnet_open = _strict_flag(_num(basic.get("bonnetStatus")))
    boot_open = _strict_flag(_num(basic.get("bootStatus")))
    sunroof_open = _strict_flag(_num(basic.get("sunroofStatus")))

    return {
        "vin": vin.upper(),
        "ts": ts_ms if ts_ms is not None else time.time() * 1000.0,
        "source": source,
        "statusTs": _num(status.get("statusTime")),
        "soc": soc,
        "rangeKm": range_km,
        "odometerKm": odometer_km,
        "auxV": aux_v,
        "extTempC": _temp_val(_num(basic.get("exteriorTemperature"))),
        "intTempC": _temp_val(_num(basic.get("interiorTemperature"))),
        "tyreFlBar": _tyre_bar(_num(basic.get("frontLeftTyrePressure"))),
        "tyreFrBar": _tyre_bar(_num(basic.get("frontRightTyrePressure"))),
        "tyreRlBar": _tyre_bar(_num(basic.get("rearLeftTyrePressure"))),
        "tyreRrBar": _tyre_bar(_num(basic.get("rearRightTyrePressure"))),
        "locked": _strict_flag(_num(basic.get("lockStatus"))),
        "doorsOpen": (0 if doors_open == 0 else None) if cached else doors_open,
        "windowsOpen": (0 if windows_open == 0 else None) if cached else windows_open,
        "doorsOpenMask": (0 if doors_open == 0 else None) if cached else doors_mask,
        "windowsOpenMask": (0 if windows_open == 0 else None) if cached else windows_mask,
        "bonnetOpen": (0 if bonnet_open == 0 else None) if cached else bonnet_open,
        "bootOpen": (0 if boot_open == 0 else None) if cached else boot_open,
        "sunroofOpen": (0 if sunroof_open == 0 else None) if cached else sunroof_open,
        "handbrake": None if cached else _strict_flag(_num(basic.get("handBrake"))),
        "engineOn": _strict_flag(_num(basic.get("engineStatus"))),
        "powerMode": int(round(pm_raw)) if pm_raw is not None and not _is_no_value(pm_raw) else None,
        "speedKmh": speed_kmh,
        "heading": heading,
        "journeyId": int(round(jid_raw)) if jid_raw is not None and jid_raw > 0 else None,
        "journeyDistanceKm": round(jdist_raw) / 10.0 if jdist_raw is not None and 0 <= jdist_raw < 100000 else None,
        "climateOn": _climate_flag(_num(basic.get("remoteClimateStatus"))),
        "seatHeatLeft": seat_l,
        "seatHeatRight": seat_r,
        "steeringHeat": _strict_flag(_num(basic.get("steeringHeatLevel"))),
        "charging": charging_flag,
        "chargeCode": None if charge_code == -128 else charge_code,
        "gunConnected": gun_connected,
        "chargingPowerKw": power_kw,
        "chargingVoltageV": voltage_v,
        "chargingCurrentA": current_a,
        "chargeAcVoltageV": ac_v,
        "chargeAcCurrentA": ac_a,
        "chargeRequestedCurrentA": req_a,
        "chargeCurrentLimitA": charge_limit_a,
        "batteryHeat": battery_heat,
        "chargeRemainingMin": remaining_min,
        "targetSoc": target_soc,
        "chargingDurationMin": charging_duration_min,
        "mileageSinceChargeKm": mileage_since_charge,
        "energySinceChargeKwh": energy_since_charge,
        "batteryCapacityKwh": battery_cap,
        "lat": lat,
        "lon": lon,
    }
