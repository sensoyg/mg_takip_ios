/* MG Takip Self-Hosted Dashboard — Safe DOM, zero untrusted innerHTML */
(() => {
  "use strict";

  const TOKEN_KEY = "mgt_session_token";
  const SVG_NS = "http://www.w3.org/2000/svg";

  const state = {
    token: localStorage.getItem(TOKEN_KEY) || "",
    activeTab: "overview",
    activeVin: "",
    overview: null,
    charges: [],
    selectedChargeId: null,
    compareChargeId: "",
    selectedChargeDetail: null,
    trips: [],
    selectedTripId: null,
    selectedTripDetail: null,
    routeMode: "speed",
    health: null,
    settings: null,
    liveWs: null,
    liveReconnectTimer: null,
    livePingTimer: null,
    liveBackoffMs: 1000,
    liveConnected: false,
    liveAuthSent: false,
    mg4controlConnected: false,
    liveData: null,
    lastLiveTs: 0,
  };

  // --- DOM Helpers ---
  const $ = (id) => document.getElementById(id);

  function el(tag, attrs = {}, children = []) {
    const node = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs)) {
      if (v === null || v === undefined || v === false) continue;
      if (k === "class") node.className = v;
      else if (k === "text") node.textContent = String(v);
      else if (k.startsWith("on") && typeof v === "function") node.addEventListener(k.slice(2), v);
      else node.setAttribute(k, String(v));
    }
    for (const child of Array.isArray(children) ? children : [children]) {
      if (child === null || child === undefined) continue;
      node.append(typeof child === "string" || typeof child === "number" ? document.createTextNode(String(child)) : child);
    }
    return node;
  }

  function svgEl(tag, attrs = {}) {
    const node = document.createElementNS(SVG_NS, tag);
    for (const [k, v] of Object.entries(attrs)) {
      if (v !== null && v !== undefined) node.setAttribute(k, String(v));
    }
    return node;
  }

  function toast(message, kind = "info") {
    const region = $("toast-region");
    const node = el("div", { class: `toast ${kind === "error" ? "is-error" : kind === "ok" ? "is-ok" : ""}`, text: message });
    region.append(node);
    setTimeout(() => node.remove(), 3800);
  }

  // --- Formatting Helpers ---
  function fmtNum(v, digits = 1, unit = "") {
    if (v === null || v === undefined || Number.isNaN(Number(v))) return "—";
    const s = Number(v).toLocaleString("tr-TR", { minimumFractionDigits: digits, maximumFractionDigits: digits });
    return unit ? `${s} ${unit}` : s;
  }

  function fmtDate(ms) {
    if (!ms) return "—";
    return new Date(Number(ms)).toLocaleString("tr-TR", { day: "2-digit", month: "short", hour: "2-digit", minute: "2-digit" });
  }

  function fmtShortDate(ms) {
    if (!ms) return "—";
    return new Date(Number(ms)).toLocaleDateString("tr-TR", { day: "2-digit", month: "short", year: "2-digit" });
  }

  function fmtDuration(sec) {
    if (!sec || sec <= 0) return "—";
    const m = Math.round(sec / 60);
    if (m < 60) return `${m} dk`;
    const h = Math.floor(m / 60);
    return `${h} sa ${m % 60} dk`;
  }

  function fmtBytes(b) {
    if (!b) return "0 B";
    if (b < 1024) return `${b} B`;
    if (b < 1024 * 1024) return `${(b / 1024).toFixed(1)} KB`;
    return `${(b / (1024 * 1024)).toFixed(1)} MB`;
  }

  function fmtRelative(ms) {
    if (!ms) return "Hiç";
    const diffS = Math.max(0, Math.floor((Date.now() - Number(ms)) / 1000));
    if (diffS < 60) return `${diffS} sn önce`;
    if (diffS < 3600) return `${Math.floor(diffS / 60)} dk önce`;
    if (diffS < 86400) return `${Math.floor(diffS / 3600)} sa önce`;
    return `${Math.floor(diffS / 86400)} gün önce`;
  }

  // --- API Client ---
  async function api(path, options = {}) {
    const headers = Object.assign({}, options.headers || {});
    if (state.token) headers.Authorization = `Bearer ${state.token}`;
    if (options.body && typeof options.body === "object" && !(options.body instanceof FormData)) {
      headers["Content-Type"] = "application/json";
      options.body = JSON.stringify(options.body);
    }
    const resp = await fetch(path, { ...options, headers });
    if (resp.status === 401 && path !== "/api/mobile/login") {
      clearSession();
      throw new Error("Oturum sona erdi. Tekrar giriş yapın.");
    }
    const data = await resp.json().catch(() => ({}));
    if (!resp.ok || data.ok === false) {
      throw new Error(data.message || data.detail || data.error || `HTTP ${resp.status}`);
    }
    return data;
  }

  async function downloadAuthFile(path, fallbackName) {
    try {
      const resp = await fetch(path, { headers: { Authorization: `Bearer ${state.token}` } });
      if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
      const blob = await resp.blob();
      const cd = resp.headers.get("Content-Disposition") || "";
      const match = cd.match(/filename="([^"]+)"/);
      const name = match ? match[1] : fallbackName;
      const url = URL.createObjectURL(blob);
      const a = el("a", { href: url, download: name });
      document.body.append(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 1500);
    } catch (err) {
      toast(`İndirme hatası: ${err.message}`, "error");
    }
  }

  function clearSession() {
    closeLiveWs(true);
    state.token = "";
    localStorage.removeItem(TOKEN_KEY);
    $("app-view").hidden = true;
    $("login-view").hidden = false;
  }

  // --- Dialog Light Dismiss Fallback (Modern Web Guidance) ---
  function initDialogs() {
    document.querySelectorAll("dialog").forEach((dlg) => {
      if (!("closedBy" in HTMLDialogElement.prototype)) {
        dlg.addEventListener("click", (e) => {
          const rect = dlg.getBoundingClientRect();
          const inside = e.clientX >= rect.left && e.clientX <= rect.right && e.clientY >= rect.top && e.clientY <= rect.bottom;
          if (!inside) dlg.close();
        });
      }
      dlg.querySelectorAll("[data-close-dialog]").forEach((btn) => {
        btn.addEventListener("click", () => dlg.close());
      });
    });
  }

  // --- Tabs ---
  function switchTab(tab) {
    state.activeTab = tab;
    document.querySelectorAll(".tab-btn").forEach((b) => {
      const active = b.dataset.tab === tab;
      b.classList.toggle("is-active", active);
      b.setAttribute("aria-selected", active ? "true" : "false");
    });
    document.querySelectorAll(".tab-panel").forEach((p) => {
      p.hidden = p.id !== `tab-${tab}`;
    });
    loadTabData(tab);
  }

  async function loadTabData(tab) {
    try {
      if (tab === "overview") await loadOverview();
      else if (tab === "charges") await loadCharges();
      else if (tab === "trips") await loadTrips();
      else if (tab === "health") await loadHealth();
      else if (tab === "settings") await loadSettings();
    } catch (err) {
      toast(err.message, "error");
    }
  }

  function vinQuery() {
    return state.activeVin ? `vin=${encodeURIComponent(state.activeVin)}` : "";
  }

  // --- Live 1 Hz WebSocket (first-frame auth, zero token in URL) ---
  function closeLiveWs(resetData = false) {
    if (state.liveReconnectTimer) {
      clearTimeout(state.liveReconnectTimer);
      state.liveReconnectTimer = null;
    }
    if (state.livePingTimer) {
      clearInterval(state.livePingTimer);
      state.livePingTimer = null;
    }
    if (state.liveWs) {
      const ws = state.liveWs;
      state.liveWs = null;
      try {
        ws.onopen = null;
        ws.onmessage = null;
        ws.onerror = null;
        ws.onclose = null;
        ws.close(1000, "client_close");
      } catch (_) {}
    }
    state.liveConnected = false;
    state.liveAuthSent = false;
    if (resetData) {
      state.mg4controlConnected = false;
      state.liveData = null;
      state.lastLiveTs = 0;
      state.liveBackoffMs = 1000;
    }
  }

  function scheduleLiveReconnect() {
    if (!state.token || document.visibilityState === "hidden" || state.liveReconnectTimer) return;
    const delay = state.liveBackoffMs;
    state.liveBackoffMs = Math.min(30000, state.liveBackoffMs * 2);
    state.liveReconnectTimer = setTimeout(() => {
      state.liveReconnectTimer = null;
      connectLiveWs();
    }, delay);
  }

  function sendLiveSubscribe() {
    if (state.liveWs && state.liveWs.readyState === WebSocket.OPEN && state.liveAuthSent) {
      try {
        state.liveWs.send(JSON.stringify({ type: "subscribe", vin: state.activeVin || null }));
      } catch (_) {}
    }
  }

  function connectLiveWs() {
    if (!state.token || document.visibilityState === "hidden") return;
    if (state.liveWs && (state.liveWs.readyState === WebSocket.OPEN || state.liveWs.readyState === WebSocket.CONNECTING)) return;
    if (typeof WebSocket === "undefined") return;

    const proto = location.protocol === "https:" ? "wss:" : "ws:";
    const url = `${proto}//${location.host}/api/v1/live/ws`;
    let ws;
    try {
      ws = new WebSocket(url);
    } catch (_) {
      scheduleLiveReconnect();
      return;
    }
    state.liveWs = ws;
    state.liveAuthSent = false;

    ws.onopen = () => {
      if (state.liveWs !== ws) return;
      state.liveBackoffMs = 1000;
      try {
        ws.send(JSON.stringify({ type: "auth", token: state.token, vin: state.activeVin || null }));
        state.liveAuthSent = true;
      } catch (_) {}
      if (state.livePingTimer) clearInterval(state.livePingTimer);
      state.livePingTimer = setInterval(() => {
        if (state.liveWs === ws && ws.readyState === WebSocket.OPEN) {
          try {
            ws.send(JSON.stringify({ type: "ping", ts: Date.now() }));
          } catch (_) {}
        }
      }, 25000);
    };

    ws.onmessage = (event) => {
      if (state.liveWs !== ws) return;
      let msg;
      try {
        msg = JSON.parse(event.data);
      } catch (_) {
        return;
      }
      if (!msg || typeof msg !== "object") return;
      if (msg.type === "status" || msg.type === "live_frame") {
        applyLivePayload(msg);
      }
    };

    ws.onerror = () => {};

    ws.onclose = (ev) => {
      if (state.livePingTimer) {
        clearInterval(state.livePingTimer);
        state.livePingTimer = null;
      }
      if (state.liveWs === ws) {
        state.liveWs = null;
        state.liveConnected = false;
        state.liveAuthSent = false;
      }
      if (ev && ev.code === 4401) {
        clearSession();
        return;
      }
      if (state.token && document.visibilityState !== "hidden") {
        scheduleLiveReconnect();
      }
    };
  }

  function applyLivePayload(msg) {
    if (msg.vin && state.activeVin && msg.vin !== state.activeVin) return;
    if (!state.activeVin && msg.vin) state.activeVin = msg.vin;

    const frameTs = Number(msg.ts ?? msg.data?.ts ?? msg.lastSeenAt ?? 0);
    if (msg.type === "live_frame" && frameTs > 0 && state.lastLiveTs > 0 && frameTs < state.lastLiveTs) {
      return;
    }

    state.liveConnected = true;
    if (typeof msg.mg4controlConnected === "boolean") {
      state.mg4controlConnected = msg.mg4controlConnected;
    }

    if (msg.data && typeof msg.data === "object") {
      if (frameTs === 0 || frameTs >= state.lastLiveTs) {
        if (msg.type === "status") {
          state.liveData = { ...msg.data };
        } else {
          state.liveData = { ...(state.liveData || {}), ...msg.data };
          if (state.liveData.charging === 0) {
            delete state.liveData.chargingPowerKw;
            delete state.liveData.chargingVoltageV;
            delete state.liveData.chargingCurrentA;
          }
          if (msg.data.acCurrentCode === 4 && !(msg.data.chargeCurrentLimitA > 0)) {
            delete state.liveData.chargeCurrentLimitA;
          }
        }
        if (frameTs > state.lastLiveTs) state.lastLiveTs = frameTs;
      }
    }

    renderHeroState(state.overview, state.liveData, msg.lastSeenAt);
  }

  function renderHeroState(ov, liveOverride, lastSeenOverride) {
    const vin = ov?.activeVin || state.activeVin || "";
    const isConnected = Boolean(state.mg4controlConnected || (!state.liveConnected && ov?.mg4controlConnected));
    const isMg4Live = Boolean(isConnected || ov?.mg4controlLive);
    const s = ov?.latestSample || {};
    const t = ov?.latest1hz || {};
    const d = liveOverride && typeof liveOverride === "object" ? liveOverride : {};

    const soc = d.soc ?? t.soc ?? s.soc;
    const range = d.rangeKm ?? t.range_km ?? s.rangeKm;
    const odo = d.odometerKm ?? t.odometer_km ?? s.odometerKm;
    const extT = d.extTempC ?? t.outside_temp_c ?? s.extTempC;
    const batT = d.battTempC ?? t.batt_temp_c ?? s.battTempC;
    const locked = d.locked ?? s.locked;
    const rawCharging = d.charging ?? (t.charging === 1 || s.charging === 1 ? 1 : t.charging === 0 || s.charging === 0 ? 0 : null);
    const isCharging = rawCharging === 1;
    const pwr = isCharging ? Math.abs(d.chargingPowerKw ?? d.powerKw ?? t.power_kw ?? s.chargingPowerKw ?? 0) : (d.powerKw ?? t.power_kw);
    const speedKmh = d.speedKmh ?? t.speed_kmh ?? s.speedKmh;
    const hasLiveSpeed = speedKmh !== null && speedKmh !== undefined && Number.isFinite(Number(speedKmh)) && Number(speedKmh) >= 0.5;

    $("vehicle-subtitle").textContent = vin
      ? `${vin} · ${isConnected ? "MG4Control canlı 1 Hz" : isMg4Live ? "MG4Control canlı" : "iSmart takip"}`
      : "Araç bekleniyor";

    const dot = $("live-dot");
    dot.classList.toggle("is-live", isMg4Live || isCharging);
    dot.classList.toggle("is-warn", ov?.ismart?.status === "auth_failed");

    const statusText = isCharging
      ? "Şarj Oluyor"
      : isConnected && hasLiveSpeed
        ? `Canlı Sürüş · ${fmtNum(speedKmh, 0, "km/sa")}`
        : isMg4Live
          ? "Canlı Sürüş / Aktif"
          : locked === 1
            ? "Kilitli · Park"
            : "Son Durum";
    $("hero-status-label").textContent = statusText;
    $("hero-soc").textContent = soc !== null && soc !== undefined ? Math.round(soc) : "—";
    $("hero-range").textContent = range !== null && range !== undefined ? Math.round(range) : "—";
    $("hero-odo").textContent = odo !== null && odo !== undefined ? fmtNum(odo, 0, "km") : "—";
    $("hero-temp").textContent = `${extT !== null && extT !== undefined ? fmtNum(extT, 0, "°C") : "—"} / ${batT !== null && batT !== undefined ? fmtNum(batT, 0, "°C") : "—"}`;
    $("hero-power").textContent = pwr !== null && pwr !== undefined ? fmtNum(pwr, 1, "kW") : "—";
    $("hero-source").textContent = isConnected
      ? (hasLiveSpeed ? `MG4Control canlı 1 Hz · ${fmtNum(speedKmh, 0, "km/sa")}` : "MG4Control canlı 1 Hz")
      : isMg4Live
        ? "MG4Control 1 Hz"
        : d.source || s.source || "—";

    const fill = $("hero-soc-fill");
    fill.style.width = `${Math.max(0, Math.min(100, Number(soc || 0)))}%`;
    fill.classList.toggle("is-charging", isCharging);
    fill.classList.toggle("is-low", soc !== null && soc !== undefined && soc < 20 && !isCharging);

    const lastSeen = lastSeenOverride ?? (state.lastLiveTs > 0 ? state.lastLiveTs : ov?.mg4controlLastSeenAt);
    $("kpi-mg4-seen").textContent = `MG4Control: ${isConnected ? "Canlı 1 Hz" : fmtRelative(lastSeen)}`;
  }

  // --- Overview ---
  async function loadOverview() {
    const q = vinQuery() ? `?${vinQuery()}` : "";
    const [ov, chg, trp] = await Promise.all([
      api(`/api/v1/overview${q}`),
      api(`/api/v1/charges?limit=5${vinQuery() ? "&" + vinQuery() : ""}`),
      api(`/api/v1/trips?limit=5${vinQuery() ? "&" + vinQuery() : ""}`),
    ]);
    state.overview = ov;
    if (!state.activeVin && ov.activeVin) {
      state.activeVin = ov.activeVin;
      sendLiveSubscribe();
    }

    const sel = $("vehicle-select");
    sel.replaceChildren();
    if (ov.vehicles.length > 1) {
      for (const v of ov.vehicles) {
        const opt = el("option", { value: v.vin, text: v.name || v.model || v.vin });
        if (v.vin === ov.activeVin) opt.selected = true;
        sel.append(opt);
      }
      sel.hidden = false;
    } else {
      sel.hidden = true;
    }

    const activeVeh = ov.vehicles.find((v) => v.vin === ov.activeVin);
    $("vehicle-title").textContent = activeVeh ? activeVeh.name || activeVeh.model || "MG4" : "MG4";

    const restTs = Math.max(Number(ov.latest1hz?.ts || 0), Number(ov.latestSample?.ts || 0));
    if (!state.liveConnected || restTs >= state.lastLiveTs) {
      state.mg4controlConnected = Boolean(ov.mg4controlConnected);
    }
    const useLiveOverride = state.lastLiveTs > restTs && state.liveData ? state.liveData : null;
    renderHeroState(ov, useLiveOverride, ov.mg4controlLastSeenAt);

    const tot = ov.totals;
    $("kpi-distance").textContent = fmtNum(tot.distanceKm, 1, "km");
    $("kpi-trip-count").textContent = `${tot.tripCount} yolculuk`;
    $("kpi-net-kwh").textContent = fmtNum(tot.netKwh, 1, "kWh");
    $("kpi-regen-kwh").textContent = `Rejen: ${fmtNum(tot.regenKwh, 1, "kWh")}`;
    $("kpi-charged-kwh").textContent = fmtNum(tot.chargedKwh, 1, "kWh");
    $("kpi-charge-cost").textContent = `${fmtNum(tot.chargeCostTry, 2, "TL")} (${tot.chargeCount} şarj)`;
    $("kpi-weighted-price").textContent = fmtNum(tot.weightedEnergyPriceTry, 2, "TL/kWh");
    $("kpi-trip-cost").textContent = `Yolculuk: ${fmtNum(tot.tripCostTry, 2, "TL")}`;
    $("kpi-raw-points").textContent = tot.raw1hzPoints.toLocaleString("tr-TR");
    $("kpi-storage").textContent = `DB: ${fmtBytes(ov.storage.dbSizeBytes)} · ${ov.storage.backupCount} yedek`;
    $("kpi-ismart").textContent = ov.ismart.linked ? (ov.ismart.status === "ok" ? "Bağlı" : "Hata") : "Bağlı değil";

    renderCompactList($("overview-charges"), chg.charges, (c) =>
      el("div", { class: "list-row" }, [
        el("div", { class: "list-row-left" }, [
          el("span", { text: `${c.isDc ? "DC" : "AC"} · ${fmtDate(c.startTs)}` }),
          el("span", { class: "muted", text: `%${Math.round(c.startSoc ?? 0)} → %${Math.round(c.endSoc ?? 0)} · Tepe ${fmtNum(c.peakKw, 1, "kW")}` }),
        ]),
        el("div", { class: "list-row-right" }, [
          el("div", { text: fmtNum(c.energyKwh, 1, "kWh") }),
          el("div", { class: "muted", text: fmtNum(c.costTry, 2, "TL") }),
        ]),
      ]),
      "Henüz şarj kaydı yok."
    );

    renderCompactList($("overview-trips"), trp.trips, (tItem) =>
      el("div", { class: "list-row" }, [
        el("div", { class: "list-row-left" }, [
          el("span", { text: fmtDate(tItem.startTs) }),
          el("span", { class: "muted", text: `${fmtNum(tItem.distanceKm, 1, "km")} · ${fmtNum(tItem.avgKwhPer100km, 1, "kWh/100km")}` }),
        ]),
        el("div", { class: "list-row-right" }, [
          el("div", { text: fmtNum(tItem.netKwh, 2, "kWh") }),
          el("div", { class: "muted", text: fmtNum(tItem.costTry, 2, "TL") }),
        ]),
      ]),
      "Henüz yolculuk kaydı yok."
    );
  }

  function renderCompactList(container, items, renderFn, emptyText) {
    container.replaceChildren();
    if (!items || items.length === 0) {
      container.append(el("div", { class: "empty-state", text: emptyText }));
      return;
    }
    items.forEach((item) => container.append(renderFn(item)));
  }

  // --- Charges ---
  async function loadCharges() {
    const data = await api(`/api/v1/charges?limit=100${vinQuery() ? "&" + vinQuery() : ""}`);
    state.charges = data.charges || [];
    $("charges-count").textContent = String(state.charges.length);
    const list = $("charges-list");
    list.replaceChildren();

    if (state.charges.length === 0) {
      list.append(el("div", { class: "empty-state", text: "Henüz şarj oturumu yok." }));
      $("charge-detail-title").textContent = "Şarj oturumu yok";
      $("charge-chart").replaceChildren(el("div", { class: "empty-state", text: "MG4Control veri gönderdiğinde eğri burada görünecek." }));
      $("btn-charge-cost").disabled = true;
      $("btn-charge-csv").disabled = true;
      return;
    }

    if (!state.selectedChargeId || !state.charges.some((c) => c.id === state.selectedChargeId)) {
      state.selectedChargeId = state.charges[0].id;
    }

    const cmpSel = $("charge-compare-select");
    cmpSel.replaceChildren(el("option", { value: "", text: "Tek oturum" }));
    for (const c of state.charges) {
      const btn = el("button", {
        type: "button",
        class: `session-item ${c.id === state.selectedChargeId ? "is-selected" : ""}`,
        onclick: () => {
          state.selectedChargeId = c.id;
          loadCharges();
        },
      }, [
        el("div", { class: "session-top" }, [
          el("span", { text: fmtDate(c.startTs) }),
          el("span", { class: `badge ${c.isDc ? "badge-blue" : "badge-green"}`, text: c.isDc ? "DC" : "AC" }),
        ]),
        el("div", { class: "session-bottom" }, [
          el("span", { text: `%${Math.round(c.startSoc ?? 0)} → %${Math.round(c.endSoc ?? 0)} · ${fmtNum(c.energyKwh, 1, "kWh")}` }),
          el("span", { text: fmtNum(c.costTry, 2, "TL") }),
        ]),
      ]);
      list.append(btn);
      if (c.id !== state.selectedChargeId) {
        const opt = el("option", { value: c.id, text: `${c.isDc ? "DC" : "AC"} · ${fmtShortDate(c.startTs)} · ${fmtNum(c.peakKw, 0, "kW")}` });
        if (c.id === state.compareChargeId) opt.selected = true;
        cmpSel.append(opt);
      }
    }

    await loadChargeDetail(state.selectedChargeId);
  }

  async function loadChargeDetail(chargeId) {
    const detail = await api(`/api/v1/charges/${encodeURIComponent(chargeId)}`);
    state.selectedChargeDetail = detail;
    const c = detail.charge;
    $("charge-detail-title").textContent = `${c.isDc ? "DC Hızlı Şarj" : "AC Şarj"} · ${fmtDate(c.startTs)}`;
    $("charge-detail-sub").textContent = `${fmtDuration(c.durationS)} · ${c.pointCount} ham nokta${c.costOverride ? " · Fatura girildi" : ""}`;
    $("btn-charge-cost").disabled = false;
    $("btn-charge-csv").disabled = false;

    const strip = $("charge-metrics");
    const metrics = [
      metricCell("Enerji", fmtNum(c.energyKwh, 2, "kWh")),
      metricCell("Tepe / Ort.", `${fmtNum(c.peakKw, 1)} / ${fmtNum(c.avgKw, 1, "kW")}`),
      metricCell("SoC", `%${Math.round(c.startSoc ?? 0)} → %${Math.round(c.endSoc ?? 0)}`),
    ];
    if (c.battTempStartC !== null && c.battTempStartC !== undefined || c.battTempMaxC !== null && c.battTempMaxC !== undefined) {
      metrics.push(metricCell("Batarya °C", `${fmtNum(c.battTempStartC, 0)} → ${fmtNum(c.battTempMaxC, 0, "°C")}`));
    }
    metrics.push(metricCell("Maliyet", `${fmtNum(c.costTry, 2, "TL")} (${fmtNum(c.unitPriceTry, 2)})`));
    strip.replaceChildren(...metrics);

    if (state.compareChargeId && state.compareChargeId !== chargeId) {
      const comp = await api(`/api/v1/charges/compare?a=${encodeURIComponent(chargeId)}&b=${encodeURIComponent(state.compareChargeId)}`);
      $("compare-legend").hidden = false;
      renderChargeCompareChart(comp.a.bins || [], comp.b.bins || []);
    } else {
      $("compare-legend").hidden = true;
      renderChargeSingleChart(detail.points || []);
    }
  }

  function metricCell(label, val) {
    return el("div", { class: "mini-stat" }, [
      el("span", { class: "label", text: label }),
      el("span", { class: "val", text: val }),
    ]);
  }

  function _median(vals) {
    const s = [...vals].sort((a, b) => a - b);
    const mid = Math.floor(s.length / 2);
    return s.length % 2 === 1 ? s[mid] : (s[mid - 1] + s[mid]) / 2;
  }

  function binChargePointsBySoc(rawPoints) {
    const buckets = new Map();
    for (const p of rawPoints) {
      if (p.soc === null || p.soc === undefined || !Number.isFinite(p.soc)) continue;
      if (p.powerKw === null || p.powerKw === undefined || !Number.isFinite(p.powerKw) || p.powerKw < 0) continue;
      const socBin = Math.max(0, Math.min(100, Math.round(p.soc)));
      let b = buckets.get(socBin);
      if (!b) {
        b = { soc: socBin, kw: [], temps: [], ts: [] };
        buckets.set(socBin, b);
      }
      b.kw.push(p.powerKw);
      if (p.battTempC !== null && p.battTempC !== undefined && Number.isFinite(p.battTempC)) {
        b.temps.push(p.battTempC);
      }
      if (p.ts !== null && p.ts !== undefined && Number.isFinite(p.ts)) {
        b.ts.push(p.ts);
      }
    }
    return [...buckets.values()]
      .sort((a, b) => a.soc - b.soc)
      .map((b) => {
        const activeKw = b.kw.filter((v) => v > 0.2);
        const usedKw = activeKw.length ? activeKw : b.kw;
        const sortedTs = [...b.ts].sort((a, c) => a - c);
        return {
          soc: b.soc,
          powerKw: _median(usedKw),
          battTempC: b.temps.length ? b.temps.reduce((sum, v) => sum + v, 0) / b.temps.length : null,
          ts: sortedTs.length ? sortedTs[Math.floor(sortedTs.length / 2)] : null,
        };
      });
  }

  function renderChargeSingleChart(points) {
    const box = $("charge-chart");
    box.replaceChildren();
    const valid = binChargePointsBySoc(points);
    if (valid.length < 2) {
      box.append(el("div", { class: "empty-state", text: "Eğri çizmek için yeterli SoC/kW verisi yok." }));
      return;
    }
    const W = 760, H = 260, P = { l: 48, r: 44, t: 18, b: 30 };
    const iw = W - P.l - P.r, ih = H - P.t - P.b;
    const minSoc = Math.max(0, Math.floor(Math.min(...valid.map((p) => p.soc)) - 2));
    const maxSoc = Math.min(100, Math.ceil(Math.max(...valid.map((p) => p.soc)) + 2));
    const maxKw = Math.max(10, Math.ceil(Math.max(...valid.map((p) => p.powerKw)) * 1.12));
    const temps = valid.map((p) => p.battTempC).filter((t) => t !== null && t !== undefined);
    const minT = temps.length ? Math.floor(Math.min(...temps) - 2) : 0;
    const maxT = temps.length ? Math.ceil(Math.max(...temps) + 2) : 50;

    const sx = (s) => P.l + ((s - minSoc) / Math.max(1, maxSoc - minSoc)) * iw;
    const syKw = (k) => P.t + ih - (k / maxKw) * ih;
    const syT = (t) => P.t + ih - ((t - minT) / Math.max(1, maxT - minT)) * ih;

    const svg = svgEl("svg", { viewBox: `0 0 ${W} ${H}` });
    for (let i = 0; i <= 4; i++) {
      const y = P.t + (ih / 4) * i;
      svg.append(svgEl("line", { x1: P.l, x2: W - P.r, y1: y, y2: y, stroke: "rgba(255,255,255,0.08)", "stroke-width": 1 }));
      const kwLbl = svgEl("text", { x: P.l - 8, y: y + 4, fill: "rgba(255,255,255,0.5)", "font-size": 10, "text-anchor": "end" });
      kwLbl.textContent = `${Math.round(maxKw - (maxKw / 4) * i)}`;
      svg.append(kwLbl);
      if (temps.length) {
        const tLbl = svgEl("text", { x: W - P.r + 6, y: y + 4, fill: "rgba(255,107,44,0.8)", "font-size": 10 });
        tLbl.textContent = `${Math.round(maxT - ((maxT - minT) / 4) * i)}°`;
        svg.append(tLbl);
      }
    }
    for (let i = 0; i <= 4; i++) {
      const sVal = minSoc + ((maxSoc - minSoc) / 4) * i;
      const xLbl = svgEl("text", { x: sx(sVal), y: H - 10, fill: "rgba(255,255,255,0.5)", "font-size": 10, "text-anchor": "middle" });
      xLbl.textContent = `%${Math.round(sVal)}`;
      svg.append(xLbl);
    }

    const dKw = valid.map((p, i) => `${i === 0 ? "M" : "L"}${sx(p.soc).toFixed(1)},${syKw(p.powerKw).toFixed(1)}`).join(" ");
    svg.append(svgEl("path", { d: dKw, fill: "none", stroke: "#30D158", "stroke-width": 2.4, "stroke-linejoin": "round" }));

    if (temps.length >= 2) {
      const dT = valid
        .filter((p) => p.battTempC !== null)
        .map((p, i) => `${i === 0 ? "M" : "L"}${sx(p.soc).toFixed(1)},${syT(p.battTempC).toFixed(1)}`)
        .join(" ");
      svg.append(svgEl("path", { d: dT, fill: "none", stroke: "#FF6B2C", "stroke-width": 1.6, "stroke-dasharray": "4 3" }));
    }

    const cursorLine = svgEl("line", { x1: 0, x2: 0, y1: P.t, y2: H - P.b, stroke: "rgba(255,255,255,0.35)", "stroke-width": 1, visibility: "hidden" });
    svg.append(cursorLine);
    svg.addEventListener("mousemove", (e) => {
      const rect = svg.getBoundingClientRect();
      const relX = ((e.clientX - rect.left) / rect.width) * W;
      const targetSoc = minSoc + ((relX - P.l) / iw) * (maxSoc - minSoc);
      let best = valid[0], bd = Infinity;
      for (const p of valid) {
        const d = Math.abs(p.soc - targetSoc);
        if (d < bd) { bd = d; best = p; }
      }
      cursorLine.setAttribute("x1", sx(best.soc).toFixed(1));
      cursorLine.setAttribute("x2", sx(best.soc).toFixed(1));
      cursorLine.setAttribute("visibility", "visible");
      const parts = [`SoC: %${fmtNum(best.soc, 1)}`, `Güç: ${fmtNum(best.powerKw, 1, "kW")}`];
      if (best.battTempC !== null && best.battTempC !== undefined) {
        parts.push(`Batarya: ${fmtNum(best.battTempC, 1, "°C")}`);
      }
      if (best.ts !== null && best.ts !== undefined) {
        parts.push(fmtDate(best.ts));
      }
      $("charge-readout").textContent = parts.join(" · ");
    });
    svg.addEventListener("mouseleave", () => cursorLine.setAttribute("visibility", "hidden"));
    box.append(svg);
  }

  function renderChargeCompareChart(binsA, binsB) {
    const box = $("charge-chart");
    box.replaceChildren();
    const all = [...binsA, ...binsB].filter((b) => b.kw !== null);
    if (all.length < 2) {
      box.append(el("div", { class: "empty-state", text: "Karşılaştırma için yeterli SoC dilimi yok." }));
      return;
    }
    const W = 760, H = 260, P = { l: 48, r: 22, t: 18, b: 30 };
    const iw = W - P.l - P.r, ih = H - P.t - P.b;
    const minSoc = Math.max(0, Math.min(...all.map((b) => b.soc)) - 2);
    const maxSoc = Math.min(100, Math.max(...all.map((b) => b.soc)) + 2);
    const maxKw = Math.max(10, Math.ceil(Math.max(...all.map((b) => b.kw)) * 1.12));
    const sx = (s) => P.l + ((s - minSoc) / Math.max(1, maxSoc - minSoc)) * iw;
    const sy = (k) => P.t + ih - (k / maxKw) * ih;

    const svg = svgEl("svg", { viewBox: `0 0 ${W} ${H}` });
    for (let i = 0; i <= 4; i++) {
      const y = P.t + (ih / 4) * i;
      svg.append(svgEl("line", { x1: P.l, x2: W - P.r, y1: y, y2: y, stroke: "rgba(255,255,255,0.08)", "stroke-width": 1 }));
      const lbl = svgEl("text", { x: P.l - 8, y: y + 4, fill: "rgba(255,255,255,0.5)", "font-size": 10, "text-anchor": "end" });
      lbl.textContent = `${Math.round(maxKw - (maxKw / 4) * i)}`;
      svg.append(lbl);
    }
    for (let i = 0; i <= 4; i++) {
      const s = minSoc + ((maxSoc - minSoc) / 4) * i;
      const lbl = svgEl("text", { x: sx(s), y: H - 10, fill: "rgba(255,255,255,0.5)", "font-size": 10, "text-anchor": "middle" });
      lbl.textContent = `%${Math.round(s)}`;
      svg.append(lbl);
    }

    const drawBins = (bins, color) => {
      const pts = bins.filter((b) => b.kw !== null);
      if (pts.length < 2) return;
      const d = pts.map((b, i) => `${i === 0 ? "M" : "L"}${sx(b.soc).toFixed(1)},${sy(b.kw).toFixed(1)}`).join(" ");
      svg.append(svgEl("path", { d, fill: "none", stroke: color, "stroke-width": 2.4, "stroke-linejoin": "round" }));
    };
    drawBins(binsA, "#30D158");
    drawBins(binsB, "#5AC8FA");
    $("charge-readout").textContent = `Oturum A (${binsA.length} dilim) vs Oturum B (${binsB.length} dilim)`;
    box.append(svg);
  }

  // --- Trips ---
  async function loadTrips() {
    const data = await api(`/api/v1/trips?limit=100${vinQuery() ? "&" + vinQuery() : ""}`);
    state.trips = data.trips || [];
    $("trips-count").textContent = String(state.trips.length);
    const list = $("trips-list");
    list.replaceChildren();

    if (state.trips.length === 0) {
      list.append(el("div", { class: "empty-state", text: "Henüz yolculuk kaydı yok." }));
      $("trip-detail-title").textContent = "Yolculuk yok";
      $("trip-map").replaceChildren(el("div", { class: "empty-state", text: "GPS verisi geldiğinde rota burada çizilecek." }));
      $("trip-chart").replaceChildren();
      $("btn-trip-csv").disabled = true;
      $("btn-trip-gpx").disabled = true;
      return;
    }

    if (!state.selectedTripId || !state.trips.some((t) => t.id === state.selectedTripId)) {
      state.selectedTripId = state.trips[0].id;
    }

    for (const t of state.trips) {
      list.append(
        el("button", {
          type: "button",
          class: `session-item ${t.id === state.selectedTripId ? "is-selected" : ""}`,
          onclick: () => {
            state.selectedTripId = t.id;
            loadTrips();
          },
        }, [
          el("div", { class: "session-top" }, [
            el("span", { text: fmtDate(t.startTs) }),
            el("span", { text: fmtNum(t.distanceKm, 1, "km") }),
          ]),
          el("div", { class: "session-bottom" }, [
            el("span", { text: `${fmtNum(t.avgKwhPer100km, 1, "kWh/100km")} · ${fmtDuration(t.durationS)}` }),
            el("span", { text: fmtNum(t.costTry, 2, "TL") }),
          ]),
        ])
      );
    }

    await loadTripDetail(state.selectedTripId);
  }

  async function loadTripDetail(tripId) {
    const detail = await api(`/api/v1/trips/${encodeURIComponent(tripId)}`);
    state.selectedTripDetail = detail;
    const t = detail.trip;
    $("trip-detail-title").textContent = `${fmtDate(t.startTs)} · ${fmtNum(t.distanceKm, 1, "km")}`;
    $("trip-detail-sub").textContent = `${fmtDuration(t.durationS)} · ${t.pointCount} nokta · ${t.costSource === "mg4control" ? "MG4Control maliyeti" : "Ağırlıklı ortalama"}`;
    $("btn-trip-csv").disabled = false;
    $("btn-trip-gpx").disabled = false;

    $("trip-metrics").replaceChildren(
      metricCell("Net / Tük.", `${fmtNum(t.netKwh, 2)} / ${fmtNum(t.consumedKwh, 2, "kWh")}`),
      metricCell("Rejen", fmtNum(t.regenKwh, 2, "kWh")),
      metricCell("Ort. Tüketim", fmtNum(t.avgKwhPer100km, 1, "kWh/100km")),
      metricCell("Hız (ort/maks)", `${fmtNum(t.avgSpeedKmh, 0)} / ${fmtNum(t.maxSpeedKmh, 0, "km/s")}`),
      metricCell("Rakım (+/−)", `+${fmtNum(t.ascentM, 0)} / −${fmtNum(t.descentM, 0, "m")}`),
      metricCell("Maliyet", fmtNum(t.costTry, 2, "TL"))
    );

    renderTripMap(detail.points || []);
    renderTripChart(detail.points || []);
  }

  function mercatorX(lon, z) { return ((lon + 180) / 360) * 256 * Math.pow(2, z); }
  function mercatorY(lat, z) {
    const rad = (Math.max(-85, Math.min(85, lat)) * Math.PI) / 180;
    return ((1 - Math.log(Math.tan(rad) + 1 / Math.cos(rad)) / Math.PI) / 2) * 256 * Math.pow(2, z);
  }

  function segmentColor(pt, mode) {
    if (mode === "power") {
      const p = Number(pt.powerKw ?? 0);
      if (p < -1) return "#30D158";
      if (p < 15) return "#E5E5EA";
      if (p < 45) return "#FF9F0A";
      return "#FF453A";
    }
    if (mode === "regen") {
      const p = Number(pt.powerKw ?? 0);
      return p < -0.3 ? "#30D158" : p > 25 ? "#FF453A" : "#5AC8FA";
    }
    const s = Number(pt.speedKmh ?? 0);
    if (s < 35) return "#5AC8FA";
    if (s < 85) return "#30D158";
    if (s < 115) return "#FF9F0A";
    return "#FF453A";
  }

  function renderTripMap(points) {
    const box = $("trip-map");
    box.replaceChildren();
    const gps = points.filter((p) => p.lat !== null && p.lon !== null);
    if (gps.length < 2) {
      box.append(el("div", { class: "empty-state", text: "Bu yolculukta GPS koordinatı bulunmuyor." }));
      return;
    }

    const mode = state.routeMode;
    $("route-legend").textContent =
      mode === "power" ? "Yeşil: Rejen · Beyaz: Düşük · Turuncu: Orta · Kırmızı: Yüksek kW"
      : mode === "regen" ? "Yeşil: Rejen · Mavi: Seyir · Kırmızı: Yüksek Çekiş"
      : "Mavi: <35 · Yeşil: 35–85 · Turuncu: 85–115 · Kırmızı: 115+ km/s";

    const W = box.clientWidth || 720;
    const H = box.clientHeight || 300;
    const lats = gps.map((p) => p.lat), lons = gps.map((p) => p.lon);
    const minLat = Math.min(...lats), maxLat = Math.max(...lats);
    const minLon = Math.min(...lons), maxLon = Math.max(...lons);

    let zoom = 14;
    for (let z = 16; z >= 5; z--) {
      const spanX = Math.abs(mercatorX(maxLon, z) - mercatorX(minLon, z));
      const spanY = Math.abs(mercatorY(minLat, z) - mercatorY(maxLat, z));
      if (spanX < W - 70 && spanY < H - 70) { zoom = z; break; }
    }

    const cx = (mercatorX(minLon, zoom) + mercatorX(maxLon, zoom)) / 2;
    const cy = (mercatorY(minLat, zoom) + mercatorY(maxLat, zoom)) / 2;
    const offX = W / 2 - cx;
    const offY = H / 2 - cy;

    // Lightweight CartoDB dark tile backdrop (falls back gracefully to #0a0a0b if offline)
    const tiles = el("div", { class: "map-tiles" });
    const tx0 = Math.floor((cx - W / 2) / 256);
    const tx1 = Math.floor((cx + W / 2) / 256);
    const ty0 = Math.floor((cy - H / 2) / 256);
    const ty1 = Math.floor((cy + H / 2) / 256);
    const maxTile = Math.pow(2, zoom);
    if ((tx1 - tx0 + 1) * (ty1 - ty0 + 1) <= 20) {
      for (let tx = tx0; tx <= tx1; tx++) {
        for (let ty = ty0; ty <= ty1; ty++) {
          if (ty < 0 || ty >= maxTile) continue;
          const wrapX = ((tx % maxTile) + maxTile) % maxTile;
          const img = el("img", {
            src: `https://basemaps.cartocdn.com/dark_all/${zoom}/${wrapX}/${ty}.png`,
            alt: "",
            loading: "lazy",
          });
          img.style.left = `${tx * 256 + offX}px`;
          img.style.top = `${ty * 256 + offY}px`;
          img.addEventListener("error", () => img.remove());
          tiles.append(img);
        }
      }
    }
    box.append(tiles);

    const svg = svgEl("svg", { viewBox: `0 0 ${W} ${H}` });
    for (let i = 1; i < gps.length; i++) {
      const a = gps[i - 1], b = gps[i];
      svg.append(
        svgEl("line", {
          x1: (mercatorX(a.lon, zoom) + offX).toFixed(1),
          y1: (mercatorY(a.lat, zoom) + offY).toFixed(1),
          x2: (mercatorX(b.lon, zoom) + offX).toFixed(1),
          y2: (mercatorY(b.lat, zoom) + offY).toFixed(1),
          stroke: segmentColor(b, mode),
          "stroke-width": 3.5,
          "stroke-linecap": "round",
        })
      );
    }
    const start = gps[0], end = gps[gps.length - 1];
    svg.append(svgEl("circle", { cx: mercatorX(start.lon, zoom) + offX, cy: mercatorY(start.lat, zoom) + offY, r: 5, fill: "#30D158", stroke: "#000", "stroke-width": 2 }));
    svg.append(svgEl("circle", { cx: mercatorX(end.lon, zoom) + offX, cy: mercatorY(end.lat, zoom) + offY, r: 5, fill: "#FFFFFF", stroke: "#000", "stroke-width": 2 }));
    box.append(svg);
  }

  function renderTripChart(points) {
    const box = $("trip-chart");
    box.replaceChildren();
    if (points.length < 2) {
      box.append(el("div", { class: "empty-state", text: "Grafik için yeterli nokta yok." }));
      return;
    }
    const W = 760, H = 230, P = { l: 46, r: 44, t: 16, b: 26 };
    const iw = W - P.l - P.r, ih = H - P.t - P.b;
    const t0 = points[0].ts, t1 = points[points.length - 1].ts;
    const maxSpd = Math.max(40, Math.ceil(Math.max(...points.map((p) => Number(p.speedKmh || 0))) * 1.1));
    const pwrs = points.map((p) => p.powerKw).filter((v) => v !== null && v !== undefined);
    const minP = pwrs.length ? Math.min(-20, Math.floor(Math.min(...pwrs) - 5)) : -20;
    const maxP = pwrs.length ? Math.max(20, Math.ceil(Math.max(...pwrs) + 5)) : 80;
    const sx = (ts) => P.l + ((ts - t0) / Math.max(1, t1 - t0)) * iw;
    const syS = (s) => P.t + ih - (s / maxSpd) * ih;
    const syP = (k) => P.t + ih - ((k - minP) / Math.max(1, maxP - minP)) * ih;

    const svg = svgEl("svg", { viewBox: `0 0 ${W} ${H}` });
    for (let i = 0; i <= 3; i++) {
      const y = P.t + (ih / 3) * i;
      svg.append(svgEl("line", { x1: P.l, x2: W - P.r, y1: y, y2: y, stroke: "rgba(255,255,255,0.08)", "stroke-width": 1 }));
      const sl = svgEl("text", { x: P.l - 6, y: y + 4, fill: "rgba(90,200,250,0.8)", "font-size": 10, "text-anchor": "end" });
      sl.textContent = `${Math.round(maxSpd - (maxSpd / 3) * i)}`;
      svg.append(sl);
      const pl = svgEl("text", { x: W - P.r + 6, y: y + 4, fill: "rgba(255,255,255,0.5)", "font-size": 10 });
      pl.textContent = `${Math.round(maxP - ((maxP - minP) / 3) * i)}kW`;
      svg.append(pl);
    }

    const dSpd = points.filter((p) => p.speedKmh !== null).map((p, i) => `${i === 0 ? "M" : "L"}${sx(p.ts).toFixed(1)},${syS(p.speedKmh).toFixed(1)}`).join(" ");
    if (dSpd) svg.append(svgEl("path", { d: dSpd, fill: "none", stroke: "#5AC8FA", "stroke-width": 2 }));

    const dPwr = points.filter((p) => p.powerKw !== null).map((p, i) => `${i === 0 ? "M" : "L"}${sx(p.ts).toFixed(1)},${syP(p.powerKw).toFixed(1)}`).join(" ");
    if (dPwr) svg.append(svgEl("path", { d: dPwr, fill: "none", stroke: "rgba(255,255,255,0.75)", "stroke-width": 1.3 }));

    svg.addEventListener("mousemove", (e) => {
      const rect = svg.getBoundingClientRect();
      const relX = ((e.clientX - rect.left) / rect.width) * W;
      const frac = Math.max(0, Math.min(1, (relX - P.l) / iw));
      const idx = Math.round(frac * (points.length - 1));
      const pt = points[idx];
      const parts = [
        fmtDate(pt.ts),
        `Hız: ${fmtNum(pt.speedKmh, 0, "km/s")}`,
        `Güç: ${fmtNum(pt.powerKw, 1, "kW")}`,
        `Rakım: ${fmtNum(pt.altitudeM, 0, "m")}`,
        `SoC: %${fmtNum(pt.soc, 0)}`,
      ];
      if (pt.outsideTempC !== null && pt.outsideTempC !== undefined) {
        parts.push(`Dış: ${fmtNum(pt.outsideTempC, 1, "°C")}`);
      }
      if (pt.battTempC !== null && pt.battTempC !== undefined) {
        parts.push(`Batarya: ${fmtNum(pt.battTempC, 1, "°C")}`);
      }
      $("trip-readout").textContent = parts.join(" · ");
    });
    box.append(svg);
  }

  // --- Health & Monthly Report ---
  async function loadHealth() {
    const q = vinQuery() ? `?${vinQuery()}` : "";
    const h = await api(`/api/v1/health${q}`);
    state.health = h;
    $("health-soh-val").textContent = h.latestSohPct !== null ? fmtNum(h.latestSohPct, 1) : "—";
    $("health-soh-badge").textContent = h.latestSohPct !== null ? (h.latestSohPct >= 90 ? "İyi" : "Takip") : "Veri yok";
    $("health-soh-badge").className = `badge ${h.latestSohPct !== null && h.latestSohPct < 90 ? "badge-orange" : "badge-green"}`;
    $("health-batt-temp").textContent = h.batteryTemp
      ? `Batarya °C — Min: ${fmtNum(h.batteryTemp.minC, 1)} · Ort: ${fmtNum(h.batteryTemp.avgC, 1)} · Maks: ${fmtNum(h.batteryTemp.maxC, 1)}`
      : "Batarya sıcaklık verisi henüz yok.";
    $("health-weighted-note").textContent = `Güncel ağırlıklı enerji birim fiyatı: ${fmtNum(h.weightedEnergyPriceTry, 2, "TL/kWh")}`;

    renderSohChart(h.sohTrend || []);

    $("health-tyre-ts").textContent = h.tyres ? fmtDate(h.tyres.ts) : "—";
    const mapTyres = [
      ["tyre-fl", "Ön Sol", h.tyres?.fl],
      ["tyre-fr", "Ön Sağ", h.tyres?.fr],
      ["tyre-rl", "Arka Sol", h.tyres?.rl],
      ["tyre-rr", "Arka Sağ", h.tyres?.rr],
    ];
    for (const [id, title, item] of mapTyres) {
      const card = $(id);
      const bar = item?.bar;
      const warn = bar !== null && bar !== undefined && (bar < 2.1 || bar > 3.0);
      card.classList.toggle("is-warn", warn);
      card.replaceChildren(
        el("span", { class: "label", text: title }),
        el("span", { class: "val", text: bar !== null && bar !== undefined ? fmtNum(bar, 2, "bar") : "—" }),
        el("span", { class: "sub", text: item?.tempC !== null && item?.tempC !== undefined ? fmtNum(item.tempC, 0, "°C") : "—" })
      );
    }

    const tbody = $("monthly-tbody");
    tbody.replaceChildren();
    if (!h.monthly || h.monthly.length === 0) {
      tbody.append(el("tr", {}, [el("td", { colspan: 8, class: "empty-state", text: "Henüz aylık özet verisi yok." })]));
      return;
    }
    for (const m of h.monthly) {
      tbody.append(
        el("tr", {}, [
          el("td", { "data-label": "Ay", text: m.month }),
          el("td", { "data-label": "Mesafe", class: "num", text: fmtNum(m.distanceKm, 1, "km") }),
          el("td", { "data-label": "Tüketim", class: "num", text: fmtNum(m.netKwh, 1, "kWh") }),
          el("td", { "data-label": "Rejen", class: "num", text: fmtNum(m.regenKwh, 1, "kWh") }),
          el("td", { "data-label": "Ort.", class: "num", text: fmtNum(m.avgKwhPer100km, 1) }),
          el("td", { "data-label": "Yolculuk TL", class: "num", text: fmtNum(m.tripCostTry, 2, "TL") }),
          el("td", { "data-label": "Şarj kWh", class: "num", text: fmtNum(m.chargedKwh, 1, "kWh") }),
          el("td", { "data-label": "Şarj TL", class: "num", text: fmtNum(m.chargeCostTry, 2, "TL") }),
        ])
      );
    }
  }

  function renderSohChart(trend) {
    const box = $("soh-chart");
    box.replaceChildren();
    if (trend.length < 2) {
      box.append(el("div", { class: "empty-state", text: "SoH eğrisi için en az 2 ölçüm gerekli." }));
      return;
    }
    const W = 520, H = 160, P = { l: 42, r: 16, t: 16, b: 22 };
    const iw = W - P.l - P.r, ih = H - P.t - P.b;
    const minY = Math.max(50, Math.floor(Math.min(...trend.map((p) => p.sohPct)) - 2));
    const maxY = Math.min(100, Math.ceil(Math.max(...trend.map((p) => p.sohPct)) + 1));
    const sx = (i) => P.l + (i / Math.max(1, trend.length - 1)) * iw;
    const sy = (v) => P.t + ih - ((v - minY) / Math.max(1, maxY - minY)) * ih;
    const svg = svgEl("svg", { viewBox: `0 0 ${W} ${H}` });
    for (let i = 0; i <= 2; i++) {
      const y = P.t + (ih / 2) * i;
      svg.append(svgEl("line", { x1: P.l, x2: W - P.r, y1: y, y2: y, stroke: "rgba(255,255,255,0.08)", "stroke-width": 1 }));
      const lbl = svgEl("text", { x: P.l - 6, y: y + 4, fill: "rgba(255,255,255,0.5)", "font-size": 10, "text-anchor": "end" });
      lbl.textContent = `%${Math.round(maxY - ((maxY - minY) / 2) * i)}`;
      svg.append(lbl);
    }
    const d = trend.map((p, i) => `${i === 0 ? "M" : "L"}${sx(i).toFixed(1)},${sy(p.sohPct).toFixed(1)}`).join(" ");
    svg.append(svgEl("path", { d, fill: "none", stroke: "#30D158", "stroke-width": 2.2 }));
    box.append(svg);
  }

  // --- Settings ---
  async function loadSettings() {
    const [cfgRes, ismRes, keysRes, bkRes] = await Promise.all([
      api("/api/v1/settings"),
      api("/api/v1/ismart"),
      api("/api/v1/device-keys"),
      api("/api/v1/backups"),
    ]);
    state.settings = cfgRes.settings;
    $("set-ac-price").value = cfgRes.settings.acPriceTry;
    $("set-dc-price").value = cfgRes.settings.dcPriceTry;
    $("set-poll-idle").value = cfgRes.settings.pollIdleMin;
    $("set-poll-night").value = cfgRes.settings.pollNightMin;
    $("set-poll-charging").value = cfgRes.settings.pollChargingMin ?? 5;
    $("set-mg4-win").value = cfgRes.settings.mg4controlActiveWindowMin;
    $("set-min-trip-km").value = cfgRes.settings.minTripDistanceKm ?? 0.3;
    $("settings-meta").textContent = `Alan adı: ${cfgRes.settings.domain} · Saat dilimi: ${cfgRes.settings.timezone} · Ağırlıklı maliyet: ${fmtNum(cfgRes.weightedEnergyPriceTry, 2, "TL/kWh")}`;

    const regSel = $("ismart-region");
    regSel.replaceChildren();
    for (const r of ismRes.regions || []) {
      const opt = el("option", { value: r.key, text: `${r.label} (${r.key})` });
      if (r.key === ismRes.region) opt.selected = true;
      regSel.append(opt);
    }
    $("ismart-type").value = ismRes.usernameIsEmail ? "email" : "phone";
    $("ismart-user").value = ismRes.username || "";
    $("ismart-cc").value = ismRes.phoneCountryCode || "+90";
    $("ismart-badge").textContent = ismRes.linked ? (ismRes.status === "ok" ? "Bağlı" : "Doğrulama Hatası") : "Bağlı değil";
    $("ismart-badge").className = `badge ${ismRes.linked ? (ismRes.status === "ok" ? "badge-green" : "badge-red") : ""}`;
    $("btn-ismart-unlink").hidden = !ismRes.linked;
    if (ismRes.lastError) $("ismart-desc").textContent = `Son hata: ${ismRes.lastError}`;

    renderDeviceKeys(keysRes.keys || []);
    renderBackups(bkRes.backups || []);
  }

  function renderDeviceKeys(keys) {
    const tbody = $("keys-tbody");
    tbody.replaceChildren();
    if (keys.length === 0) {
      tbody.append(el("tr", {}, [el("td", { colspan: 6, class: "empty-state", text: "Henüz cihaz anahtarı oluşturulmadı." })]));
      return;
    }
    for (const k of keys) {
      tbody.append(
        el("tr", {}, [
          el("td", { "data-label": "Etiket", text: k.label }),
          el("td", { "data-label": "Önek", class: "mono", text: `${k.keyPrefix}…` }),
          el("td", { "data-label": "VIN", class: "mono", text: k.vin || "Tümü" }),
          el("td", { "data-label": "Son Kullanım", text: fmtRelative(k.lastUsedAt) }),
          el("td", { "data-label": "Durum" }, [el("span", { class: `badge ${k.revoked ? "badge-red" : "badge-green"}`, text: k.revoked ? "İptal" : "Aktif" })]),
          el("td", { "data-label": "İşlem" }, [
            k.revoked
              ? el("span", { class: "muted", text: "—" })
              : el("button", {
                  type: "button",
                  class: "btn btn-danger btn-sm",
                  text: "İptal Et",
                  onclick: async () => {
                    try {
                      await api(`/api/v1/device-keys/${encodeURIComponent(k.id)}`, { method: "DELETE" });
                      toast("Anahtar iptal edildi.", "ok");
                      loadSettings();
                    } catch (err) {
                      toast(err.message, "error");
                    }
                  },
                }),
          ]),
        ])
      );
    }
  }

  function renderBackups(backups) {
    const tbody = $("backups-tbody");
    tbody.replaceChildren();
    if (backups.length === 0) {
      tbody.append(el("tr", {}, [el("td", { colspan: 4, class: "empty-state", text: "Henüz yedek alınmadı." })]));
      return;
    }
    for (const b of backups) {
      tbody.append(
        el("tr", {}, [
          el("td", { "data-label": "Dosya", class: "mono", text: b.filename }),
          el("td", { "data-label": "Boyut", class: "num", text: fmtBytes(b.size) }),
          el("td", { "data-label": "Tarih", text: fmtDate(b.createdAt) }),
          el("td", { "data-label": "İndir" }, [
            el("button", {
              type: "button",
              class: "btn btn-secondary btn-sm",
              text: "İndir",
              onclick: () => downloadAuthFile(`/api/v1/backups/${encodeURIComponent(b.filename)}`, b.filename),
            }),
          ]),
        ])
      );
    }
  }

  // --- Wire Events ---
  function bindEvents() {
    $("login-form").addEventListener("submit", async (e) => {
      e.preventDefault();
      $("login-error").hidden = true;
      $("login-submit").disabled = true;
      try {
        const res = await api("/api/mobile/login", {
          method: "POST",
          body: { email: $("login-email").value.trim(), password: $("login-password").value, name: "MG Takip Web" },
        });
        state.token = res.token;
        localStorage.setItem(TOKEN_KEY, res.token);
        $("login-password").value = "";
        enterApp();
      } catch (err) {
        $("login-error").textContent = err.message;
        $("login-error").hidden = false;
      } finally {
        $("login-submit").disabled = false;
      }
    });

    document.querySelectorAll(".tab-btn").forEach((b) => {
      b.addEventListener("click", () => switchTab(b.dataset.tab));
    });
    document.querySelectorAll("[data-goto]").forEach((b) => {
      b.addEventListener("click", () => switchTab(b.dataset.goto));
    });

    $("vehicle-select").addEventListener("change", (e) => {
      state.activeVin = e.target.value;
      state.selectedChargeId = null;
      state.selectedTripId = null;
      state.liveData = null;
      state.lastLiveTs = 0;
      state.mg4controlConnected = false;
      sendLiveSubscribe();
      loadTabData(state.activeTab);
    });

    $("btn-refresh").addEventListener("click", async () => {
      $("btn-refresh").disabled = true;
      try {
        await api("/api/mobile/action", { method: "POST", body: { action: "refresh", payload: state.activeVin ? { vin: state.activeVin } : {} } });
        toast("Araç durumu yenilendi.", "ok");
        await loadTabData(state.activeTab);
      } catch (err) {
        toast(err.message, "error");
      } finally {
        $("btn-refresh").disabled = false;
      }
    });

    $("btn-logout").addEventListener("click", async () => {
      try { await api("/api/v1/logout", { method: "POST" }); } catch (_) {}
      clearSession();
    });

    $("charge-compare-select").addEventListener("change", (e) => {
      state.compareChargeId = e.target.value;
      if (state.selectedChargeId) loadChargeDetail(state.selectedChargeId);
    });

    $("btn-charge-cost").addEventListener("click", () => {
      const c = state.selectedChargeDetail?.charge;
      if (!c) return;
      $("cost-dialog-meta").textContent = `${fmtDate(c.startTs)} · ${fmtNum(c.energyKwh, 2, "kWh")}`;
      $("cost-total-input").value = c.costTry ?? "";
      $("cost-unit-input").value = c.unitPriceTry ?? "";
      $("dialog-charge-cost").showModal();
    });

    $("charge-cost-form").addEventListener("submit", async (e) => {
      e.preventDefault();
      const c = state.selectedChargeDetail?.charge;
      if (!c) return;
      const totalRaw = $("cost-total-input").value.trim();
      const unitRaw = $("cost-unit-input").value.trim();
      const body = {};
      if (totalRaw !== "") body.costTry = Number(totalRaw);
      else if (unitRaw !== "") body.unitPriceTry = Number(unitRaw);
      try {
        await api(`/api/v1/charges/${encodeURIComponent(c.id)}/cost`, { method: "PATCH", body });
        $("dialog-charge-cost").close();
        toast("Şarj faturası güncellendi ve yolculuk maliyetleri yeniden hesaplandı.", "ok");
        loadCharges();
      } catch (err) {
        toast(err.message, "error");
      }
    });

    $("btn-charge-csv").addEventListener("click", () => {
      if (state.selectedChargeId) downloadAuthFile(`/api/v1/charges/${encodeURIComponent(state.selectedChargeId)}/export`, `charge_${state.selectedChargeId}.csv`);
    });

    document.querySelectorAll("[data-route-mode]").forEach((b) => {
      b.addEventListener("click", () => {
        state.routeMode = b.dataset.routeMode;
        document.querySelectorAll("[data-route-mode]").forEach((x) => x.classList.toggle("is-active", x === b));
        if (state.selectedTripDetail) renderTripMap(state.selectedTripDetail.points || []);
      });
    });

    $("btn-trip-csv").addEventListener("click", () => {
      if (state.selectedTripId) downloadAuthFile(`/api/v1/trips/${encodeURIComponent(state.selectedTripId)}/export?format=csv`, `trip_${state.selectedTripId}.csv`);
    });
    $("btn-trip-gpx").addEventListener("click", () => {
      if (state.selectedTripId) downloadAuthFile(`/api/v1/trips/${encodeURIComponent(state.selectedTripId)}/export?format=gpx`, `trip_${state.selectedTripId}.gpx`);
    });

    $("settings-form").addEventListener("submit", async (e) => {
      e.preventDefault();
      try {
        await api("/api/v1/settings", {
          method: "PUT",
          body: {
            acPriceTry: Number($("set-ac-price").value),
            dcPriceTry: Number($("set-dc-price").value),
            pollIdleMin: Number($("set-poll-idle").value),
            pollNightMin: Number($("set-poll-night").value),
            pollChargingMin: Number($("set-poll-charging").value),
            mg4controlActiveWindowMin: Number($("set-mg4-win").value),
            minTripDistanceKm: Number($("set-min-trip-km").value),
          },
        });
        toast("Ayarlar kaydedildi.", "ok");
        loadSettings();
      } catch (err) {
        toast(err.message, "error");
      }
    });

    $("ismart-form").addEventListener("submit", async (e) => {
      e.preventDefault();
      try {
        await api("/api/v1/ismart", {
          method: "POST",
          body: {
            region: $("ismart-region").value,
            usernameIsEmail: $("ismart-type").value === "email",
            username: $("ismart-user").value.trim(),
            phoneCountryCode: $("ismart-cc").value.trim(),
            password: $("ismart-pass").value,
          },
        });
        $("ismart-pass").value = "";
        toast("iSmart hesabı doğrulandı ve bağlandı.", "ok");
        loadSettings();
      } catch (err) {
        toast(err.message, "error");
      }
    });

    $("btn-ismart-unlink").addEventListener("click", async () => {
      try {
        await api("/api/v1/ismart", { method: "DELETE" });
        toast("iSmart bağlantısı kaldırıldı.", "ok");
        loadSettings();
      } catch (err) {
        toast(err.message, "error");
      }
    });

    $("key-form").addEventListener("submit", async (e) => {
      e.preventDefault();
      try {
        const res = await api("/api/v1/device-keys", {
          method: "POST",
          body: { label: $("key-label").value.trim(), vin: $("key-vin").value.trim() || null },
        });
        $("key-label").value = "";
        $("key-vin").value = "";
        $("new-key-value").textContent = res.key.key;
        $("dialog-new-key").showModal();
        loadSettings();
      } catch (err) {
        toast(err.message, "error");
      }
    });

    $("btn-copy-key").addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText($("new-key-value").textContent);
        toast("Anahtar panoya kopyalandı.", "ok");
      } catch (_) {
        toast("Otomatik kopyalama başarısız; metni seçip kopyalayın.", "error");
      }
    });

    $("btn-backup-run").addEventListener("click", async () => {
      $("btn-backup-run").disabled = true;
      try {
        await api("/api/v1/backups/run", { method: "POST" });
        toast("Yeni SQLite yedeği oluşturuldu.", "ok");
        loadSettings();
      } catch (err) {
        toast(err.message, "error");
      } finally {
        $("btn-backup-run").disabled = false;
      }
    });
  }

  function enterApp() {
    $("login-view").hidden = true;
    $("app-view").hidden = false;
    switchTab("overview");
    connectLiveWs();
  }

  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "hidden") {
      closeLiveWs(false);
    } else if (state.token) {
      connectLiveWs();
    }
  });

  initDialogs();
  bindEvents();
  if (state.token) enterApp();
  else $("login-view").hidden = false;
})();
