// WhereHaveIBeen Wrapped: a story of cards built from /me/wrapped (the
// account's own year, computed on the server) and /wrapped/group (group
// totals, sums and counts only). Both answer 202 while the server computes;
// the page polls until they're ready.

const WR = (() => {
    const KM_PER_MI = 1.609344;
    const FT_PER_M = 3.28084;
    const EARTH_KM = 40075;
    const MOON_KM = 384400;
    const MONTHS = ["January", "February", "March", "April", "May", "June", "July",
        "August", "September", "October", "November", "December"];
    const WEEKDAYS = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];
    const THEMES = ["blue", "amber", "green", "ink", "rose", "violet"];

    let cards = [];
    let index = 0;
    let storyReady = false;
    let tz = "America/Los_Angeles";

    // -- formatting ----------------------------------------------------------
    const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({
        "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
    }[c]));
    const num = (n, d = 0) => formatNumber(n, d);
    const mi = (km) => km / KM_PER_MI;
    const big = (n) => (n >= 100 ? num(n) : n >= 10 ? num(n, 1) : num(n, 1));

    function placeName(p) {
        if (!p) return "somewhere quiet";
        const region = p.cc === "US" ? p.admin1 : p.country;
        return esc(region && region !== p.name ? `${p.name}, ${region}` : p.name);
    }

    function dateFromTst(tst, opts = { month: "long", day: "numeric" }) {
        return new Date(tst * 1000).toLocaleDateString("en-US", Object.assign({ timeZone: tz }, opts));
    }

    function dateFromIso(iso, opts = { weekday: "long", month: "long", day: "numeric" }) {
        const [y, m, d] = iso.split("-").map(Number);
        return new Date(y, m - 1, d).toLocaleDateString("en-US", opts);
    }

    function duration(seconds) {
        const h = Math.floor(seconds / 3600);
        const m = Math.round((seconds % 3600) / 60);
        return h ? `${h}h ${m}m` : `${m} min`;
    }

    function argmax(arr) {
        let best = 0;
        arr.forEach((v, i) => { if (v > arr[best]) best = i; });
        return best;
    }

    function rankChip(pct) {
        return pct ? `<span class="chip-rank">Top ${pct}% of the group</span>` : "";
    }

    // -- networking ------------------------------------------------------------
    async function fetchReady(url, onProgress) {
        for (;;) {
            const resp = await fetch(url);
            if (resp.status === 401) {
                window.location.href = "/";
                throw new Error("signed out");
            }
            if (resp.status === 202) {
                const body = await resp.json().catch(() => ({}));
                if (onProgress) onProgress(body.progress);
                const wait = Number(resp.headers.get("Retry-After") || 2);
                await new Promise((r) => setTimeout(r, Math.max(1, wait) * 1000));
                continue;
            }
            if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
            return resp.json();
        }
    }

    // One bar for the whole wait: your year (most of it) and the group's
    // totals. The server reports `overall` across every stage, so the bar
    // keeps moving; it only reaches the end when the story is ready.
    const load = { me: 0, meDone: false, meStage: "queued", group: 0, groupDone: false, groupP: null, shown: 0 };
    const STAGES = {
        queued: "Waiting for the server…",
        fetching: "Reading every point you recorded this year…",
        summarizing: "Counting miles, towns and Highway 9 runs…",
        "new roads": "Comparing this year's roads with every year before…",
        finishing: "Almost there…",
    };

    function paintProgress() {
        const fill = document.getElementById("loaderFill");
        const note = document.getElementById("loadingNote");
        const me = load.meDone ? 1 : load.me;
        const grp = load.groupDone ? 1 : load.group;
        // If the group was ready from the start, your year is the whole bar.
        const wMe = load.groupDone && load.group === 0 ? 1 : 0.7;
        const frac = Math.min(0.99, wMe * me + (1 - wMe) * grp);
        load.shown = Math.max(load.shown, frac); // never jump backwards
        fill.style.width = `${Math.max(4, load.shown * 100)}%`;
        if (!load.meDone) {
            note.textContent = STAGES[load.meStage] || STAGES.queued;
        } else if (!load.groupDone) {
            const p = load.groupP;
            note.textContent = p && p.total
                ? `Adding up everyone's year: ${Math.min(p.total, p.done + 1)} of ${p.total} people…`
                : "Adding up everyone's year…";
        } else {
            note.textContent = "Ready";
        }
    }

    function onMeProgress(p) {
        if (!p) return;
        load.me = p.overall ?? load.me;
        load.meStage = p.stage || load.meStage;
        paintProgress();
    }

    function onGroupProgress(p) {
        if (!p) return;
        load.group = p.overall ?? load.group;
        load.groupP = p;
        paintProgress();
    }

    // -- cards -------------------------------------------------------------------
    function card(theme, html, opts = {}) {
        cards.push(Object.assign({ theme, html }, opts));
    }

    // A card whose top half is a map of the moment it describes.
    function mapCard(theme, map, html) {
        card(theme, `<div class="wcard__map wcard__map--hero"></div><div class="wcard__text">${html}</div>`,
            { map, layout: "map" });
    }

    function stat(value, unit, sub) {
        return `<div class="big"><span class="big__num">${value}</span>${unit ? ` <span class="big__unit">${unit}</span>` : ""}</div>` +
            (sub ? `<p class="big__sub">${sub}</p>` : "");
    }

    // -- drawings (inline SVG, animated by CSS when their card becomes active) --
    const TAU = Math.PI * 2;
    const f1 = (n) => Math.round(n * 10) / 10;

    // The year as twelve little month calendars, each day shaded by distance.
    function calendarSvg(byDay, year, joinedIso) {
        const kms = Object.values(byDay).filter((v) => v > 0).sort((a, b) => a - b);
        const q = (p) => kms.length ? kms[Math.min(kms.length - 1, Math.floor(p * kms.length))] : 1;
        const steps = [q(0.25), q(0.5), q(0.75), q(0.92)];
        const today = isoFromTst(Date.now() / 1000);
        const cell = 12, gap = 2.5, pitch = cell + gap;
        const mw = 7 * pitch - gap, mh = 14 + 6 * pitch - gap, gx = 16, gy = 14;
        let out = "";
        let n = 0;
        for (let mo = 0; mo < 12; mo++) {
            const ox = (mo % 3) * (mw + gx), oy = Math.floor(mo / 3) * (mh + gy);
            out += `<text x="${f1(ox)}" y="${f1(oy + 10)}" class="cal__m">${MONTHS[mo].slice(0, 3)}</text>`;
            const first = (new Date(year, mo, 1).getDay() + 6) % 7; // Monday first
            const len = new Date(year, mo + 1, 0).getDate();
            for (let d = 1; d <= len; d++) {
                const iso = `${year}-${String(mo + 1).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
                const km = byDay[iso] || 0;
                // Before joining or still to come: outlined, not "stayed home".
                const level = (joinedIso && iso < joinedIso) || iso > today ? "pre"
                    : km <= 0 ? 0 : 1 + steps.filter((st) => km > st).length;
                const k = first + d - 1;
                out += `<rect class="cal__d cal__d--${level}" x="${f1(ox + (k % 7) * pitch)}" y="${f1(oy + 14 + Math.floor(k / 7) * pitch)}" width="${cell}" height="${cell}" rx="2.5" style="--i:${n++}"></rect>`;
            }
        }
        const w = 3 * mw + 2 * gx, h = 4 * mh + 3 * gy;
        return `<svg class="viz cal" viewBox="0 0 ${f1(w)} ${f1(h)}" role="img" aria-label="Every day of ${year}, shaded by distance">${out}</svg>`;
    }

    // The Earth with an orbit that fills to how far around it you went.
    function globeSvg(laps) {
        const R = 64, cx = 110, cy = 110;
        const rings = [];
        let left = laps;
        for (let i = 0; i < 4 && left > 0; i++) {
            rings.push({ r: 80 + i * 11, frac: Math.min(1, left) });
            left -= 1;
        }
        const meridians = [-50, -20, 20, 50].map((x) =>
            `<ellipse cx="${cx}" cy="${cy}" rx="${Math.abs(R * Math.sin(x * Math.PI / 180))}" ry="${R}" class="globe__grid"></ellipse>`).join("");
        const parallels = [-35, 0, 35].map((y) => {
            const yy = cy + R * Math.sin(y * Math.PI / 180);
            const rx = R * Math.cos(y * Math.PI / 180);
            return `<ellipse cx="${cx}" cy="${yy}" rx="${rx}" ry="${rx * 0.18}" class="globe__grid"></ellipse>`;
        }).join("");
        const arcs = rings.map((g, i) => {
            const len = TAU * g.r;
            const to = len * (1 - g.frac);
            const a = -Math.PI / 2 + TAU * g.frac;
            const last = i === rings.length - 1;
            return `<circle cx="${cx}" cy="${cy}" r="${g.r}" class="globe__track"></circle>
                <circle cx="${cx}" cy="${cy}" r="${g.r}" class="globe__arc" transform="rotate(-90 ${cx} ${cy})"
                    style="--len:${f1(len)};--to:${f1(to)};--delay:${i * 1.1}s"></circle>
                ${last ? `<circle cx="${f1(cx + g.r * Math.cos(a))}" cy="${f1(cy + g.r * Math.sin(a))}" r="7" class="globe__car" style="--delay:${i * 1.1 + 1.3}s"></circle>` : ""}`;
        }).join("");
        return `<svg class="viz globe" viewBox="0 0 220 220" role="img" aria-label="${num(laps * 100)}% of the way around the Earth">
            <defs><radialGradient id="globeFill" cx="35%" cy="30%" r="75%"><stop offset="0" stop-color="#fff" stop-opacity=".55"/><stop offset="1" stop-color="#fff" stop-opacity=".12"/></radialGradient></defs>
            <circle cx="${cx}" cy="${cy}" r="${R}" fill="url(#globeFill)"></circle>${meridians}${parallels}${arcs}
            <text x="${cx}" y="${cy + 8}" class="globe__pct">${laps >= 1 ? num(laps, 1) + "×" : num(laps * 100) + "%"}</text>
        </svg>`;
    }

    // 24 bars around a clock face, one per hour, longest = busiest.
    function clockSvg(byHour) {
        const cx = 110, cy = 110, r0 = 38, rMax = 96;
        const max = Math.max(...byHour) || 1;
        const top = argmax(byHour);
        const bars = byHour.map((km, h) => {
            const a = -Math.PI / 2 + TAU * (h + 0.5) / 24;
            const r1 = r0 + (rMax - r0) * Math.max(0.04, km / max);
            const x0 = cx + r0 * Math.cos(a), y0 = cy + r0 * Math.sin(a);
            const x1 = cx + r1 * Math.cos(a), y1 = cy + r1 * Math.sin(a);
            return `<line x1="${f1(x0)}" y1="${f1(y0)}" x2="${f1(x1)}" y2="${f1(y1)}" class="clock__bar${h === top ? " is-top" : ""}" style="--i:${h}"></line>`;
        }).join("");
        const labels = [["12a", 0], ["6a", 6], ["12p", 12], ["6p", 18]].map(([t, h]) => {
            const a = -Math.PI / 2 + TAU * h / 24;
            return `<text x="${f1(cx + 24 * Math.cos(a))}" y="${f1(cy + 24 * Math.sin(a) + 4)}" class="clock__lbl">${t}</text>`;
        }).join("");
        return `<svg class="viz clock" viewBox="0 0 220 220" role="img" aria-label="Distance by hour of day">
            <circle cx="${cx}" cy="${cy}" r="${r0 - 4}" class="clock__face"></circle>${bars}${labels}</svg>`;
    }

    // Earth on the left, the Moon on the right, the group's miles in between.
    function moonSvg(frac) {
        const x0 = 34, x1 = 286, y = 60;
        const len = x1 - x0 - 48;
        const reach = Math.min(1, frac);
        return `<svg class="viz moon" viewBox="0 0 320 120" role="img" aria-label="${num(frac * 100)}% of the way to the Moon">
            <line x1="${x0 + 26}" y1="${y}" x2="${x1 - 22}" y2="${y}" class="moon__path"></line>
            <line x1="${x0 + 26}" y1="${y}" x2="${f1(x0 + 26 + len * reach)}" y2="${y}" class="moon__done" style="--len:${f1(len * reach)}"></line>
            <circle cx="${f1(x0 + 26 + len * reach)}" cy="${y}" r="6" class="globe__car" style="--delay:1.4s"></circle>
            <circle cx="${x0}" cy="${y}" r="24" class="moon__earth"></circle>
            <circle cx="${x1}" cy="${y}" r="16" class="moon__moon"></circle>
            <text x="${x0}" y="${y + 44}" class="moon__lbl">Earth</text>
            <text x="${x1}" y="${y + 44}" class="moon__lbl">Moon</text>
        </svg>`;
    }

    // A card with a drawing above (or below) its text.
    function vizCard(theme, svg, html, below = false) {
        const v = `<div class="wcard__visual">${svg}</div>`;
        card(theme, below ? `<div class="wcard__text">${html}</div>${v}` : `${v}<div class="wcard__text">${html}</div>`,
            { layout: "viz" });
    }

    function isoFromTst(tst) {
        // en-CA formats as YYYY-MM-DD.
        return new Date(tst * 1000).toLocaleDateString("en-CA", { timeZone: tz });
    }

    function buildPersonal(me) {
        const year = me.year;
        const g = me.ground;
        const ranks = me.ranks || {};
        // First year on the map: "new" means everything, and the months before
        // the first fix are "not yet", not "stayed home".
        const firstYear = !!me.coverage.first_year;
        const joinedIso = firstYear && me.coverage.first_tst ? isoFromTst(me.coverage.first_tst) : null;
        const joinedLate = joinedIso && joinedIso > `${year}-01-14`;

        const introLead = joinedLate
            ? `You joined on ${dateFromTst(me.coverage.first_tst)}. ${num(me.coverage.days_tracked)} days on the map since. Tap to see where they took you.`
            : `${num(me.coverage.days_tracked)} days on the map. Tap to see where they took you.`;
        vizCard("blue", calendarSvg(me.by_day_km || {}, year, joinedLate ? joinedIso : null), `
            <p class="wcard__kicker">WhereHaveIBeen Wrapped</p>
            <h1 class="wcard__title wcard__title--hero">Your ${year}</h1>
            <p class="wcard__lead">${introLead}</p>`, true);

        if (g.distance_km > 0) {
            const laps = g.distance_km / EARTH_KM;
            const compare = laps >= 1
                ? `That's ${num(laps, 1)}× around the Earth.`
                : `That's ${num(laps * 100)}% of the way around the Earth.`;
            vizCard("amber", globeSvg(laps), `
                <p class="wcard__kicker">On the ground</p>
                ${stat(num(mi(g.distance_km)), "miles")}
                <p class="wcard__lead">${compare}</p>
                ${rankChip(ranks.ground_km)}`);

            const m = argmax(g.by_month_km);
            const max = Math.max(...g.by_month_km) || 1;
            const bars = g.by_month_km.map((km, i) => `
                <div class="bars__col${i === m ? " is-top" : ""}">
                    <div class="bars__bar" style="height:${Math.max(2, (100 * km) / max)}%"></div>
                    <span class="bars__lbl">${MONTHS[i][0]}</span>
                </div>`).join("");
            card("green", `
                <p class="wcard__kicker">Month by month</p>
                <h2 class="wcard__title">${MONTHS[m]} was your biggest month</h2>
                <p class="wcard__lead">${num(mi(g.by_month_km[m]))} miles <span class="metric">${num(g.by_month_km[m])} km</span></p>
                <div class="bars">${bars}</div>
                ${joinedLate ? `<p class="wcard__note">Since you joined in ${MONTHS[Number(joinedIso.slice(5, 7)) - 1]}.</p>` : ""}`);
        }

        if (g.longest_drive) {
            const d = g.longest_drive;
            mapCard("ink", { lines: d.track, ends: true }, `
                <p class="wcard__kicker">Longest drive</p>
                ${stat(num(mi(d.distance_km)), "miles")}
                <p class="wcard__lead">${placeName(d.from)} to ${placeName(d.to)}</p>
                <p class="wcard__note">${dateFromTst(d.start_tst)} · ${duration(d.end_tst - d.start_tst)}</p>`);
        }

        if (g.busiest_day) {
            const wd = argmax(g.by_weekday_km);
            mapCard("violet", { lines: g.busiest_day.track, ends: true }, `
                <p class="wcard__kicker">Biggest day</p>
                ${stat(num(mi(g.busiest_day.distance_km)), "miles")}
                <p class="wcard__lead">${dateFromIso(g.busiest_day.date)}</p>
                <p class="wcard__note">Your favourite day to drive: ${WEEKDAYS[wd]}s.</p>`);
        }

        Object.entries(me.routes || {}).forEach(([id, r]) => {
            if (!r.runs) return;
            const m = argmax(r.by_month);
            const wd = argmax(r.by_weekday);
            const climbs = Object.entries(r.climbs).filter(([, n]) => n)
                .map(([side, n]) => `${num(n)} from ${esc(r.sides[side].replace(/ side$/, ""))}`).join(" · ");
            mapCard("rose", { many: r.list.map((run) => run.track || []), point: r.finish_point }, `
                <p class="wcard__kicker">${esc(r.name)} runs to ${esc(r.finish)}</p>
                ${stat(num(r.runs), r.runs === 1 ? "run" : "runs")}
                ${climbs ? `<p class="wcard__lead">${climbs}</p>` : ""}
                <p class="wcard__note">Mostly ${WEEKDAYS[wd]}s. ${MONTHS[m]} was the big month.</p>
                ${rankChip(ranks["route:" + id])}`);
        });

        const s = me.speed;
        if (s.top_kmh) {
            const sparse = (me.coverage.median_moving_gap_s || 0) > 60;
            mapCard("amber", { lines: s.top_track, point: s.top_point }, `
                <p class="wcard__kicker">Top speed</p>
                ${stat(num(s.top_kmh / KM_PER_MI), "mph")}
                <p class="wcard__lead">${dateFromTst(s.top_tst)}, near ${placeName(s.top_place)}</p>
                ${s.fastest_ground ? `<p class="wcard__note">Also ${num(s.fastest_ground.kmh / KM_PER_MI)} mph near ${placeName(s.fastest_ground.place)}. That was a train, right?</p>` : ""}
                <p class="wcard__fine">${sparse ? "The fastest your phone happened to record. " : ""}Only you can see this.</p>`);
        }

        const t = me.traffic;
        if (t.available && t.minutes >= 10) {
            const html = `
                <p class="wcard__kicker">Stuck in traffic</p>
                ${t.minutes >= 120 ? stat(num(t.minutes / 60, 1), "hours") : stat(num(t.minutes), "minutes")}
                <p class="wcard__lead">crawling on the highway this year</p>
                ${t.worst_day ? `<p class="wcard__note">Worst: ${dateFromIso(t.worst_day.date)}, in red.</p>` : ""}`;
            if (t.worst_day && t.worst_day.track && t.worst_day.track.length) {
                mapCard("ink", { lines: t.worst_day.track, jams: t.worst_day.jams }, html);
            } else {
                card("ink", html);
            }
        }

        const p = me.places;
        if (p.cities) {
            const placesHtml = `
                <p class="wcard__kicker">Places</p>
                <div class="trio">
                    <div><b>${num(p.cities)}</b><span>towns</span></div>
                    <div><b>${num(p.states)}</b><span>states &amp; regions</span></div>
                    <div><b>${num(p.countries)}</b><span>${p.countries === 1 ? "country" : "countries"}</span></div>
                </div>
                <p class="wcard__note">Stopped in ${num(p.cities)} towns and passed through ${num(p.passed_through)} more. ${p.country_list.map((c) => esc(c.name)).join(" · ")}</p>
                ${rankChip(ranks.cities)}`;
            if (p.pins && p.pins.length) mapCard("green", { pins: p.pins }, placesHtml);
            else card("green", placesHtml);

            if (p.top.length) {
                const list = `
                    <p class="wcard__kicker">Where you spent your days</p>
                    <ol class="toplist toplist--compact">${p.top.map((x) => `
                        <li><span class="toplist__name">${placeName(x)}${x.home ? ' <em>home</em>' : ""}</span>
                        <span class="toplist__val">${num(x.days)} days</span></li>`).join("")}
                    </ol>`;
                if (p.heat && p.heat.length) mapCard("blue", { heat: p.heat, labels: p.top }, list);
                else card("blue", list);
            }
        }

        if (me.furthest && me.furthest.distance_km > 50) {
            const f = me.furthest;
            mapCard("violet", { lines: f.track || [], point: [f.lon, f.lat], minZoom: 4 }, `
                <p class="wcard__kicker">Furthest from home</p>
                ${stat(num(mi(f.distance_km)), "miles")}
                <p class="wcard__lead">${placeName(f.place)}</p>
                <p class="wcard__note">${dateFromTst(f.tst)}</p>`);
        }

        const fl = me.flights;
        if (fl.count) {
            const html = `
                <p class="wcard__kicker">In the air</p>
                ${stat(num(fl.count), fl.count === 1 ? "flight" : "flights")}
                <p class="wcard__lead">${num(mi(fl.distance_km))} miles up there</p>
                ${fl.longest ? `<p class="wcard__note">Longest: ${placeName(fl.longest.from)} to ${placeName(fl.longest.to)}</p>` : ""}`;
            if (fl.longest && fl.longest.coords) {
                mapCard("blue", { lines: [fl.longest.coords], dashed: true, ends: true }, html);
            } else {
                card("blue", html);
            }
        }

        const nr = me.new_roads;
        if (nr && firstYear && nr.feature) {
            mapCard("green", { feature: nr.feature, focus: true }, `
                <p class="wcard__kicker">New roads</p>
                <h2 class="wcard__title">Every road was new</h2>
                <p class="wcard__lead">Your first year on the map: ${num(mi(nr.approx_km))} miles of road, all of it first-time.</p>`);
        } else if (nr && !firstYear && nr.approx_km > 1) {
            mapCard("green", { feature: nr.feature, focus: true }, `
                <p class="wcard__kicker">New roads</p>
                ${stat(num(mi(nr.approx_km)), "miles")}
                <p class="wcard__lead">of road you'd never been on before ${year}</p>`);
        }

        if (me.altitude && me.altitude.max_m > 300) {
            const a = me.altitude;
            mapCard("ink", { lines: a.track || [], point: a.point, minZoom: 9 }, `
                <p class="wcard__kicker">Highest point</p>
                ${stat(num(a.max_m * FT_PER_M), "ft")}
                <p class="wcard__lead">near ${placeName(a.place)}</p>
                <p class="wcard__note">${dateFromTst(a.tst)}</p>`);
        }

        if (g.distance_km > 0) {
            const h = argmax(g.by_hour_km);
            const label = new Date(2000, 0, 1, h).toLocaleTimeString("en-US", { hour: "numeric" });
            vizCard("violet", clockSvg(g.by_hour_km), `
                <p class="wcard__kicker">Rush hour</p>
                <h2 class="wcard__title">Most on the move around ${label}</h2>
                ${g.late_night_drives ? `<p class="wcard__lead">${num(g.late_night_drives)} drives started between midnight and 4am.</p>` : ""}`);
        }
    }

    function buildGroup(grp) {
        if (!grp || !grp.contributors) return;
        card("rose", `
            <p class="wcard__kicker">Everyone</p>
            <h2 class="wcard__title">Meanwhile, the whole group…</h2>
            <p class="wcard__lead">${num(grp.contributors)} people on WhereHaveIBeen in ${grp.year}. These are totals only, nobody's individual numbers.</p>`);

        if (grp.ground_km != null) {
            const moons = grp.ground_km / MOON_KM;
            vizCard("amber", moonSvg(moons), `
                <p class="wcard__kicker">Together</p>
                ${stat(num(mi(grp.ground_km)), "miles")}
                <p class="wcard__lead">${moons >= 1 ? `${num(moons, 1)}× the way to the Moon.` : `${num(moons * 100)}% of the way to the Moon.`}</p>
                ${grp.flights != null ? `<p class="wcard__note">Plus ${num(grp.flights)} flights.</p>` : ""}`);
        }

        Object.values(grp.routes || {}).forEach((r) => {
            if (r.runs == null || !r.runs) return;
            const html = `
                <p class="wcard__kicker">${esc(r.name)}, all of us</p>
                ${stat(num(r.runs), "runs")}
                <p class="wcard__lead">up to ${esc(r.finish)}, by ${num(r.drivers)} different drivers</p>`;
            if (r.line) mapCard("rose", { lines: r.line, point: r.finish_point, road: true }, html);
            else card("rose", html);
        });

        if (grp.top_cities && grp.top_cities.length) {
            const cities = grp.top_cities.slice(0, 5);
            const list = `
                <p class="wcard__kicker">The group's favourite places</p>
                <ol class="toplist toplist--compact">${cities.map((c) => `
                    <li><span class="toplist__name">${placeName(c)}</span>
                    <span class="toplist__val">${num(c.visitors)} of us</span></li>`).join("")}
                </ol>`;
            if (cities.some((c) => c.lat != null)) mapCard("blue", { bubbles: cities.filter((c) => c.lat != null) }, list);
            else card("blue", list);
        }

        const extras = [];
        if (grp.countries != null) extras.push(`<div><b>${num(grp.countries)}</b><span>countries</span></div>`);
        if (grp.cities != null) extras.push(`<div><b>${num(grp.cities)}</b><span>towns stopped in</span></div>`);
        if (grp.traffic_hours != null) extras.push(`<div><b>${num(grp.traffic_hours)}</b><span>hours in traffic</span></div>`);
        if (grp.new_roads_km2 != null) extras.push(`<div><b>${num(grp.new_roads_km2)}</b><span>km² of new ground</span></div>`);
        if (extras.length || grp.busiest_day) {
            card("green", `
                <p class="wcard__kicker">Group stats</p>
                ${extras.length ? `<div class="grid4">${extras.join("")}</div>` : ""}
                ${grp.busiest_day ? `<p class="wcard__note">The group's biggest day: ${dateFromIso(grp.busiest_day.date)}, ${num(mi(grp.busiest_day.distance_km))} miles between us.</p>` : ""}`);
        }
    }

    function buildOutro(me) {
        const g = me.ground;
        const tiles = [
            [num(mi(g.distance_km)), "miles"],
            [num(me.places.cities), "towns"],
            [num(me.places.countries), me.places.countries === 1 ? "country" : "countries"],
        ];
        Object.values(me.routes || {}).forEach((r) => { if (r.runs) tiles.push([num(r.runs), `${esc(r.name)} runs`]); });
        if (me.flights.count) tiles.push([num(me.flights.count), "flights"]);
        if (!me.coverage.first_year && me.new_roads?.approx_km > 1) tiles.push([num(mi(me.new_roads.approx_km)), "miles of new road"]);
        const text = `My ${me.year} on WhereHaveIBeen: ` + tiles.map(([v, l]) => `${v} ${l.replace(/&amp;/g, "&")}`).join(", ") + ".";
        card("ink", `
            <p class="wcard__kicker">That was ${me.year}</p>
            <div class="grid4 grid4--outro">${tiles.slice(0, 6).map(([v, l]) => `<div><b>${v}</b><span>${l}</span></div>`).join("")}</div>
            <div class="actions">
                <button type="button" class="btn-pill" data-copy="${esc(text)}">Copy summary</button>
                <a class="btn-pill btn-pill--ghost" href="/">Back to the map</a>
            </div>
            <p class="wcard__fine">The summary contains only these totals, no places or routes.</p>`);
    }

    // -- rendering ---------------------------------------------------------------
    function render() {
        const deck = document.getElementById("storyDeck");
        const bars = document.getElementById("storyBars");
        deck.innerHTML = cards.map((c, i) =>
            `<section class="wcard wcard--${c.theme}${c.layout ? " wcard--" + c.layout : ""}" data-i="${i}"><div class="wcard__body">${c.html}</div></section>`).join("");
        bars.innerHTML = cards.map(() => `<span class="story__bar"><span></span></span>`).join("");
        deck.querySelectorAll("[data-copy]").forEach((btn) => btn.addEventListener("click", async (e) => {
            e.stopPropagation();
            try {
                await navigator.clipboard.writeText(btn.dataset.copy);
                btn.textContent = "Copied";
            } catch (err) {
                btn.textContent = "Couldn't copy";
            }
        }));
        go(0);
    }

    function go(i) {
        if (!storyReady) return; // nothing to move to while the server computes
        index = Math.max(0, Math.min(cards.length - 1, i));
        document.querySelectorAll("#storyDeck .wcard").forEach((el, k) => {
            el.classList.toggle("is-active", k === index);
            el.classList.toggle("is-past", k < index);
        });
        document.querySelectorAll("#storyBars .story__bar").forEach((el, k) => {
            el.classList.toggle("is-done", k < index);
            el.classList.toggle("is-active", k === index);
        });
        const c = cards[index];
        if (c && c.map && !c.mapReady) {
            c.mapReady = true;
            const el = document.querySelector(`#storyDeck .wcard[data-i="${index}"] .wcard__map`);
            if (el) setTimeout(() => drawMap(el, c.map, c.theme), 60);
        }
    }

    // Track colour per card theme: dark enough to read on the map, with a
    // white casing underneath so it stands off any tile.
    const INK = { blue: "#1f4f8f", amber: "#c0560f", green: "#127a43", ink: "#1f6fd1", rose: "#c8203f", violet: "#5b3fc4" };

    // Leaflet lines are SVG paths, so they can be drawn on like a pen.
    function animate(layer, ms) {
        const el = layer.getElement && layer.getElement();
        if (!el || !el.getTotalLength || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
        const len = el.getTotalLength();
        el.style.strokeDasharray = `${len} ${len}`;
        el.style.strokeDashoffset = len;
        el.getBoundingClientRect();
        el.style.transition = `stroke-dashoffset ${ms}ms ease-in-out`;
        el.style.strokeDashoffset = 0;
    }

    // The bounds of the parts within ~300 km of the part with the most new
    // road around it, so a year of road trips doesn't shrink to specks.
    function busiestRegion(feature) {
        const g = feature && feature.geometry;
        if (!g) return null;
        const polys = g.type === "MultiPolygon" ? g.coordinates : g.type === "Polygon" ? [g.coordinates] : [];
        const parts = polys.map((rings) => {
            const b = L.latLngBounds(rings[0].map((c) => [c[1], c[0]]));
            const sw = b.getSouthWest(), ne = b.getNorthEast();
            return { b, c: b.getCenter(), w: Math.max(1e-6, (ne.lat - sw.lat) * (ne.lng - sw.lng)) };
        });
        if (!parts.length) return null;
        let best = null;
        parts.forEach((p) => {
            const near = parts.filter((q) => p.c.distanceTo(q.c) < 300000);
            const weight = near.reduce((a, q) => a + q.w, 0);
            if (!best || weight > best.weight) best = { weight, near };
        });
        return best.near.reduce((b, q) => b.extend(q.b), L.latLngBounds(best.near[0].b.getSouthWest(), best.near[0].b.getNorthEast()));
    }

    function drawMap(el, spec, theme) {
        const m = L.map(el, {
            zoomControl: false, attributionControl: true, scrollWheelZoom: false, zoomSnap: 0.25,
            // Mercator stops at ~85°; never show the grey beyond it.
            maxBounds: [[-85, -720], [85, 720]], maxBoundsViscosity: 1,
        });
        m.attributionControl.setPrefix(false);
        L.tileLayer("https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png", {
            attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>',
        }).addTo(m);
        // Keep taps and drags on the map from flipping the card.
        ["click", "pointerdown", "pointerup"].forEach((t) => el.addEventListener(t, (e) => e.stopPropagation()));

        const color = INK[theme] || "#1f4f8f";
        const ll = (c) => [c[1], c[0]];
        const round = { lineCap: "round", lineJoin: "round" };
        const group = L.featureGroup().addTo(m);
        const drawn = [];

        (spec.lines || []).forEach((c) => {
            if (!c || c.length < 2) return;
            const pts = c.map(ll);
            if (spec.dashed) {
                L.polyline(pts, Object.assign({ color, weight: 3, dashArray: "2 8" }, round)).addTo(group);
                return;
            }
            const w = spec.road ? 7 : 4;
            L.polyline(pts, Object.assign({ color: "#fff", weight: w + 4, opacity: 0.9 }, round)).addTo(group);
            drawn.push(L.polyline(pts, Object.assign({ color, weight: w, opacity: 1 }, round)).addTo(group));
        });
        (spec.many || []).forEach((run) => run.forEach((c) => {
            if (!c || c.length < 2) return;
            drawn.push(L.polyline(c.map(ll), Object.assign({ color, weight: 3, opacity: 0.35 }, round)).addTo(group));
        }));
        (spec.jams || []).forEach((c) => {
            L.polyline(c.map(ll), Object.assign({ color: "#e0182d", weight: 9, opacity: 0.95 }, round)).addTo(group);
        });
        const lines = (spec.lines || []).filter((c) => c && c.length >= 2);
        if (spec.ends && lines.length) {
            const last = lines[lines.length - 1];
            L.circleMarker(ll(lines[0][0]), { radius: 6, color: "#fff", weight: 3, fillColor: color, fillOpacity: 1 }).addTo(group);
            L.circleMarker(ll(last[last.length - 1]), { radius: 7, color, weight: 3, fillColor: "#fff", fillOpacity: 1 }).addTo(group);
        }
        if (spec.point) {
            L.circleMarker(ll(spec.point), { radius: 10, color: "#fff", weight: 3, fillColor: color, fillOpacity: 1 }).addTo(group);
        }
        if (spec.feature) {
            L.geoJSON(spec.feature, { style: { color, weight: 2.5, opacity: 0.9, fillColor: color, fillOpacity: 0.55 } }).addTo(group);
        }

        (spec.pins || []).forEach((c) => {
            L.circleMarker(ll(c), { radius: 5, color: "#fff", weight: 2, fillColor: color, fillOpacity: 1 }).addTo(group);
        });
        if (spec.heat) {
            const max = Math.max(...spec.heat.map((c) => c[2]));
            L.heatLayer(spec.heat.map((c) => [c[1], c[0], c[2]]), {
                radius: 16, blur: 18, minOpacity: 0.35, max: Math.max(1, max * 0.35), maxZoom: 12,
            }).addTo(m);
        }
        (spec.labels || []).forEach((x, i) => {
            if (x.lat == null) return;
            L.marker([x.lat, x.lon], {
                icon: L.divIcon({ className: "maplabel", html: `<span>${i + 1}</span>`, iconSize: [24, 24] }),
            }).addTo(group);
        });
        (spec.bubbles || []).forEach((c, i) => {
            const maxV = Math.max(...spec.bubbles.map((b) => b.visitors));
            L.circleMarker([c.lat, c.lon], { radius: 10 + 18 * c.visitors / maxV, color: "#fff", weight: 2, fillColor: color, fillOpacity: 0.7 }).addTo(group);
            L.marker([c.lat, c.lon], {
                icon: L.divIcon({ className: "maplabel", html: `<span>${i + 1}</span>`, iconSize: [24, 24] }),
            }).addTo(group);
        });

        // Never zoom out past where the world fills the card (no grey bands).
        m.setMinZoom(Math.max(0, Math.ceil(Math.log2(Math.max(el.clientHeight, el.clientWidth) / 256))));

        let bounds = group.getBounds();
        if (spec.focus && spec.feature) bounds = busiestRegion(spec.feature) || bounds;
        if (spec.pins && spec.pins.length >= 20) {
            // Frame the narrowest band of longitude holding 90% of the pins,
            // so a few far-off towns (Hawaii) can't push the rest off a
            // phone-shaped map.
            const byLon = spec.pins.slice().sort((a, b) => a[0] - b[0]);
            const k = Math.ceil(byLon.length * 0.9);
            let best = 0;
            for (let i = 0; i + k <= byLon.length; i++) {
                if (byLon[i + k - 1][0] - byLon[i][0] < byLon[best + k - 1][0] - byLon[best][0]) best = i;
            }
            bounds = L.latLngBounds(byLon.slice(best, best + k).map(ll));
        }
        if (spec.heat && spec.labels && spec.labels.length && spec.labels[0].lat != null) {
            // Frame the heat around the place you spent the most days.
            const home = L.latLng(spec.labels[0].lat, spec.labels[0].lon);
            const near = spec.heat.filter((c) => home.distanceTo([c[1], c[0]]) < 40000);
            bounds = L.latLngBounds(near.map((c) => [c[1], c[0]])).extend(home);
        }
        if (bounds.isValid()) {
            m.fitBounds(bounds, { padding: [28, 28], maxZoom: 13 });
            if (spec.minZoom && spec.point && m.getZoom() < spec.minZoom) m.setView(ll(spec.point), spec.minZoom);
        } else {
            m.setView([37.2, -122], 6);
        }
        drawn.forEach((l, i) => setTimeout(() => animate(l, spec.many ? 900 : 1600), spec.many ? 150 + i * 40 : 150));
    }

    function bindNav() {
        document.getElementById("storyNext").addEventListener("click", (e) => { e.stopPropagation(); go(index + 1); });
        document.getElementById("storyPrev").addEventListener("click", (e) => { e.stopPropagation(); go(index - 1); });
        document.addEventListener("keydown", (e) => {
            if (e.key === "ArrowRight" || e.key === " ") { e.preventDefault(); go(index + 1); }
            if (e.key === "ArrowLeft") go(index - 1);
        });
        // Tap the left third to go back, anywhere else to go on; swipe works too.
        const story = document.getElementById("story");
        let x0 = null;
        let swiped = false;
        story.addEventListener("pointerdown", (e) => { x0 = e.clientX; swiped = false; });
        story.addEventListener("pointerup", (e) => {
            if (x0 === null) return;
            const dx = e.clientX - x0;
            x0 = null;
            if (Math.abs(dx) > 50) {
                swiped = true;
                go(index + (dx < 0 ? 1 : -1));
            }
        });
        story.addEventListener("click", (e) => {
            if (swiped || e.target.closest("a, button, .wcard__map")) return;
            const r = story.getBoundingClientRect();
            go(index + (e.clientX - r.left < r.width * 0.3 ? -1 : 1));
        });
    }

    function fail(msg) {
        document.getElementById("loadingTitle").textContent = msg;
        document.getElementById("loadingNote").textContent = "Refresh the page to try again.";
    }

    async function start() {
        bindNav();
        document.getElementById("story").classList.add("is-loading");
        paintProgress();
        const q = WRAPPED_YEAR ? `?year=${encodeURIComponent(WRAPPED_YEAR)}` : "";
        // Both are fetched together and the story waits for both, so you can't
        // tap ahead while the server is still computing. A group that fails
        // just leaves its cards out.
        const groupP = fetchReady(`/wrapped/group${q}`, onGroupProgress)
            .catch((err) => {
                console.log("Group stats unavailable:", err);
                return null;
            })
            .then((g) => {
                load.groupDone = true;
                paintProgress();
                return g;
            });
        let me;
        try {
            me = await fetchReady(`/me/wrapped${q}`, onMeProgress);
        } catch (err) {
            console.error("Wrapped failed:", err);
            fail("Couldn't build your year");
            return;
        }
        load.meDone = true;
        paintProgress();
        if (me.empty || !me.coverage || !me.coverage.points) {
            fail("No data for this year yet");
            document.getElementById("loadingNote").innerHTML = 'Once your phone reports a few trips, come back. <a href="/how-to-use">How to set it up</a>';
            return;
        }
        tz = me.tz || tz;
        const grp = await groupP;
        buildPersonal(me);
        buildGroup(grp);
        buildOutro(me);
        document.getElementById("loaderFill").style.width = "100%";
        storyReady = true;
        document.getElementById("story").classList.remove("is-loading");
        render();
    }

    return { start };
})();

WR.start();
