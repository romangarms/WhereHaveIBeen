// Inputs stay metric (OwnTracks and Turf produce km, km², m, km/h); display is
// imperial-first with the metric value underneath.
const KM_PER_MI = 1.609344;
const SQKM_PER_SQMI = 2.589988;
const FT_PER_M = 3.28084;

const STAT_DEFINITIONS = [
    { id: "totalDist", label: "Distance driven", flightsLabel: "Distance travelled", everyoneLabel: "Combined distance", unit: "mi" },
    { id: "totalArea", label: "Area explored", unit: "mi²" },
    { id: "placesVisited", label: "Places visited", unit: "US states", accent: true, onClick: "showVisitedPlaces" },
    { id: "highestAltitude", label: "Highest altitude", unit: "ft" },
    { id: "highestVelocity", label: "Top speed", unit: "mph" },
];

let statContext = { variant: "mine" };

function setStatContext(context) {
    statContext = Object.assign({}, statContext, context);
}

function formatNumber(n, decimals) {
    return Number(n).toLocaleString("en-US", {
        minimumFractionDigits: decimals,
        maximumFractionDigits: decimals,
    });
}

function formatMeasure(n) {
    const abs = Math.abs(n);
    const decimals = abs >= 100 ? 0 : abs >= 10 ? 1 : 2;
    return formatNumber(n, decimals);
}

function renderStatPanels(container, { variant = "mine" } = {}) {
    if (!container) return;
    setStatContext({ variant });
    container.innerHTML = "";

    STAT_DEFINITIONS.forEach((def) => {
        const clickable = variant === "mine" && def.onClick;
        const stat = document.createElement(clickable ? "button" : "div");
        stat.className = "stat" + (def.accent ? " stat--accent" : "");
        if (clickable) {
            stat.type = "button";
            stat.id = def.id + "Button";
            stat.classList.add("stat--button");
            stat.disabled = true;
            stat.setAttribute("aria-haspopup", "dialog");
            stat.addEventListener("click", () => window[def.onClick]());
        }

        const label = document.createElement("span");
        label.className = "stat__label";
        label.id = def.id + "Label";
        label.textContent = variant === "everyone" && def.everyoneLabel ? def.everyoneLabel : def.label;

        const value = document.createElement("span");
        value.className = "stat__value";
        const number = document.createElement("span");
        number.id = def.id;
        number.textContent = "—";
        const unit = document.createElement("span");
        unit.className = "stat__unit";
        unit.id = def.id + "Unit";
        unit.textContent = def.unit;
        value.append(number, " ", unit);

        const sub = document.createElement("span");
        sub.className = "stat__sub";
        sub.id = def.id + "Sub";
        sub.textContent = " ";

        stat.append(label, value, sub);

        container.appendChild(stat);
    });
}

function setStat(id, value, sub) {
    const valueEl = document.getElementById(id);
    if (!valueEl) return;
    valueEl.textContent = value;
    const subEl = document.getElementById(id + "Sub");
    if (subEl) subEl.textContent = sub || " ";
}

function showDistanceStat(km, flightsIncluded = false) {
    const notes = [formatMeasure(km) + " km"];
    if (statContext.variant === "everyone") {
        notes.push("everyone on this server");
    } else {
        notes.push(flightsIncluded ? "flights included" : "flights excluded");
        const def = STAT_DEFINITIONS.find((d) => d.id === "totalDist");
        const labelEl = document.getElementById("totalDistLabel");
        if (labelEl) labelEl.textContent = flightsIncluded ? def.flightsLabel : def.label;
    }
    setStat("totalDist", formatMeasure(km / KM_PER_MI), notes.join(" · "));
}

function blankDistanceStat() {
    const def = STAT_DEFINITIONS.find((d) => d.id === "totalDist");
    const labelEl = document.getElementById("totalDistLabel");
    if (labelEl) labelEl.textContent = def.label;
    setStat("totalDist", "—", "not measured in heatmap mode");
}

function showAreaStat(km2) {
    setStat("totalArea", formatMeasure(km2 / SQKM_PER_SQMI), formatMeasure(km2) + " km²");
}

function showVisitedStat(visited) {
    const unitEl = document.getElementById("placesVisitedUnit");
    if (unitEl) unitEl.textContent = visited?.us_states === 1 ? "US state" : "US states";
    const listed = Boolean(visited?.country_names?.length || visited?.us_state_names?.length);
    const button = document.getElementById("placesVisitedButton");
    if (button) button.disabled = !listed;
    if (!visited) {
        setStat("placesVisited", "—");
        return;
    }
    setStat("placesVisited", formatNumber(visited.us_states, 0),
        formatNumber(visited.countries, 0) + (visited.countries === 1 ? " country" : " countries")
        + (button && listed ? " · view list" : ""));
}

function showAltitudeStat(m) {
    const note = statContext.variant === "everyone" ? " · server record" : "";
    setStat("highestAltitude", formatNumber(Math.round(m * FT_PER_M), 0), formatNumber(Math.round(m), 0) + " m" + note);
}

function showSpeedStat(kmh, flightThresholdKmh) {
    let note = "";
    if (flightThresholdKmh && kmh > flightThresholdKmh) {
        note = statContext.variant === "everyone" ? " · someone was flying" : " · on a flight";
    }
    setStat("highestVelocity", formatNumber(Math.round(kmh / KM_PER_MI), 0), formatNumber(Math.round(kmh), 0) + " km/h" + note);
}
