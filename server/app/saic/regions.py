from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class RegionSpec:
    key: str
    label: str
    base_uri: str
    region_code: str
    tenant_id: str = "459771"


REGIONS: dict[str, RegionSpec] = {
    "TR": RegionSpec("TR", "Türkiye", "https://gateway-mg-tr.soimt.com/api.app/v1/", "tr"),
    "EU": RegionSpec("EU", "Avrupa", "https://gateway-mg-eu.soimt.com/api.app/v1/", "eu"),
    "AU": RegionSpec("AU", "Avustralya", "https://gateway-mg-au.soimt.com/api.app/v1/", "au"),
    "BR": RegionSpec("BR", "Brezilya", "https://gateway-mg-br.soimt.com/api.app/v1/", "br"),
    "IL": RegionSpec("IL", "İsrail", "https://gateway-mg-il.soimt.com/api.app/v1/", "il"),
    "TH": RegionSpec("TH", "Tayland", "https://gateway-mg-th.soimt.com/api.app/v1/", "th"),
    "CN": RegionSpec("CN", "Çin", "https://tap-cn.soimt.com/api.app/v1/", "cn"),
}


def resolve_region(key: str | None) -> RegionSpec:
    return REGIONS.get((key or "TR").strip().upper(), REGIONS["TR"])
