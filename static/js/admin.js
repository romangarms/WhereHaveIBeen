// Read-only troubleshooting page. Usernames, device names and client names come
// from whoever sent the request, so they are only ever inserted as text.

const MODES = { '-1': 'Quiet', 0: 'Manual', 1: 'Significant', 2: 'Move' };
const CONNECTIONS = { w: 'Wi-Fi', m: 'Mobile', o: 'Offline' };
const BATTERY_STATES = { 2: 'charging', 3: 'full' };
const TRIGGERS = {
    p: 'Background ping', c: 'Region', C: 'Region', b: 'Beacon', r: 'Requested',
    u: 'Manual', t: 'Timer', v: 'Visit',
};
const OUTCOMES = {
    ok: 'Accepted', unknown_user: 'Rejected: no such username', wrong_password: 'Rejected: wrong password',
    inactive: 'Rejected: account deactivated', cross_account: "Rejected: asked for another account's data",
    no_credentials: 'Rejected: no username or password sent',
};
const KINDS = { upload: 'Upload', view: 'Viewing data' };
const FIX_TABLE_ROWS = 500;

const $ = id => document.getElementById(id);

let users = [];
let selected = null;
// Bumped whenever the account or range changes, so late answers are dropped.
let generation = 0;
// The same for the map, which only shows the latest thing asked for.
let mapRequest = 0;
var map = null;

function el(tag, text, className) {
    const node = document.createElement(tag);
    if (text !== undefined) node.textContent = text;
    if (className) node.className = className;
    return node;
}

function fillTable(table, headings, rows, emptyText) {
    table.replaceChildren();
    if (!rows.length) {
        table.append(el('caption', emptyText, 'admin__hint'));
        return;
    }
    const head = el('tr');
    headings.forEach(h => head.append(el('th', h)));
    table.append(head);
    rows.forEach(cells => {
        const row = el('tr');
        cells.forEach(c => row.append(el('td', c ?? '—')));
        table.append(row);
    });
}

function duration(seconds) {
    if (seconds == null) return '—';
    if (seconds < 90) return `${Math.round(seconds)} s`;
    if (seconds < 5400) return `${Math.round(seconds / 60)} min`;
    if (seconds < 172800) return `${formatNumber(seconds / 3600, 1)} h`;
    return `${Math.round(seconds / 86400)} days`;
}

const ago = ts => ts ? `${duration(Math.max(0, Date.now() / 1000 - ts))} ago` : 'never';
const clock = ts => ts ? new Date(ts * 1000).toLocaleString() : '—';
const when = ts => ts ? `${clock(ts)} (${ago(ts)})` : 'never';
const metres = m => m == null ? '—' : `${formatNumber(m * FT_PER_M, 0)} ft (${formatNumber(m, 0)} m)`;
const speed = kmh => kmh == null ? '—' : `${formatNumber(kmh / KM_PER_MI, 0)} mph (${formatNumber(kmh, 0)} km/h)`;

function battery(row) {
    if (row.batt == null) return '—';
    const state = BATTERY_STATES[row.bs];
    return `${row.batt}%${state ? ` (${state})` : ''}`;
}

async function getJSON(path, params) {
    const resp = await fetch(path + (params ? '?' + params : ''));
    if (resp.status === 401) {
        window.location.href = '/';
        throw new Error('Not an admin account');
    }
    const body = await resp.json();
    if (!resp.ok) throw new Error(body.error || `Server error (HTTP ${resp.status})`);
    return body;
}

function newestReport(user) {
    return Math.max(0, ...(user.devices || []).map(d => d.tst || 0));
}

function renderUserList() {
    const wanted = $('userSearch').value.trim().toLowerCase();
    $('userList').replaceChildren(...users
        .filter(u => u.username.toLowerCase().includes(wanted))
        .map(u => {
            const button = el('button', undefined, 'admin__user');
            button.type = 'button';
            button.classList.toggle('is-unknown', !u.problems);
            button.classList.toggle('has-problem', Boolean(u.problems?.length));
            button.setAttribute('aria-current', String(u.username === selected));
            const status = !u.devices ? 'Status unknown'
                : newestReport(u) ? `Last location ${ago(newestReport(u))}` : 'No locations';
            button.append(el('strong', u.username + (u.demo ? ' (demo)' : '')), el('span', status));
            button.addEventListener('click', () => { window.location.hash = u.username; });
            const item = el('li');
            item.append(button);
            return item;
        }));
}

async function loadUsers() {
    try {
        const data = await getJSON('/admin/users');
        users = data.users;
        $('listNotice').hidden = data.recorder_ok;
        $('listNotice').textContent = "The location recorder isn't answering, so phone status is missing.";
        $('unknownSection').hidden = !data.unknown_sign_ins.length;
        $('unknownList').replaceChildren(...data.unknown_sign_ins.map(s => {
            const item = el('li');
            item.append(el('strong', s.username || '(no username)'),
                ` · ${KINDS[s.kind]} · ${s.count}× · ${ago(s.last_at)}`);
            if (s.similar_to) item.append(el('div', `Similar to ${s.similar_to}`));
            if (s.client) item.append(el('div', s.client, 'admin__hint'));
            return item;
        }));
        $('orphanSection').hidden = !data.recorder_only.length;
        $('orphanList').textContent = data.recorder_only.join(', ');
        renderUserList();
    } catch (err) {
        $('listNotice').hidden = false;
        $('listNotice').textContent = `Couldn't load accounts: ${err.message}`;
    }
}

function renderUser(user) {
    $('userName').textContent = user.username;
    $('userMeta').textContent = `Signed up ${when(user.created_at)}`
        + (user.is_active ? '' : ' · deactivated') + (user.demo ? ' · demo account' : '');

    const problems = user.problems ?? ["The location recorder isn't answering, so phone status is unknown."];
    $('problems').replaceChildren(...(problems.length
        ? problems.map(p => el('li', p))
        : [el('li', 'No problems spotted.', 'is-ok')]));

    fillTable($('deviceTable'), ['Device', 'Last location', 'Accuracy', 'Battery', 'Connection', 'Mode'],
        (user.devices || []).map(d => [d.device, when(d.tst), metres(d.acc), battery(d),
            CONNECTIONS[d.conn] || d.conn, MODES[d.m] ?? d.m]),
        user.devices ? 'No device has reported a location.' : 'Unavailable.');

    fillTable($('signInTable'), ['Type', 'Result', 'Last', 'Times', 'App'],
        user.sign_ins.map(s => [KINDS[s.kind], OUTCOMES[s.outcome] || s.outcome, when(s.last_at),
            // Accepted ones are sampled once a minute, so their count means nothing.
            s.outcome === 'ok' ? '' : s.count, s.client]),
        `None since recording began on ${clock(user.sign_ins_since)}.`);

    fillTable($('importTable'), ['File', 'Type', 'Added'],
        user.imports.map(i => [i.name || i.id, i.source, when(i.imported_at)]), 'No imports.');
}

function rangeParams() {
    const end = $('rangeEnd').value ? new Date($('rangeEnd').value) : new Date();
    const start = new Date(end.getTime() - Number($('rangeDays').value) * 86400000);
    return new URLSearchParams({ from: start.toISOString(), to: end.toISOString() });
}

const userPath = suffix => `/admin/users/${encodeURIComponent(selected)}${suffix}`;

async function loadQuality(token) {
    $('qualityNote').textContent = 'Loading…';
    $('qualityTable').replaceChildren();
    try {
        const data = await getJSON(userPath('/fixes'), rangeParams());
        if (token !== generation) return;
        $('qualityNote').textContent = `Days are in ${data.timezone}. `
            + '"Accurate" fixes are the ones the map can use. "Hours used" counts the hours the map took from that device.';
        const row = (name, day, q, used, delay) => [name, day, formatNumber(q.points, 0),
            formatNumber(q.accurate, 0), metres(q.median_acc_m), duration(q.longest_gap_s), used, delay];
        fillTable($('qualityTable'),
            ['Device', 'Day', 'Fixes', 'Accurate', 'Typical accuracy', 'Longest gap', 'Hours used', 'Typical upload delay'],
            data.devices.flatMap(d => [
                row(d.device, 'Whole range', d, d.hours_used, duration(d.median_delay_s)),
                ...d.days.map(q => row('', q.day, q, '', '')),
            ]), 'This account has no devices.');
    } catch (err) {
        if (token === generation) $('qualityNote').textContent = `Couldn't load recorded data: ${err.message}`;
    }
}

function hideLocations() {
    mapRequest++;
    $('mapBox').hidden = true;
    $('progressBar').hidden = true;
    $('fixTable').replaceChildren();
    $('mapNote').textContent = "Nothing about where they've been is loaded until you press a button. The server logs it.";
    if (map) eraseLayers();
}

function showMap() {
    $('mapBox').hidden = false;
    if (!map) {
        map = L.map('map', { preferCanvas: true }).setView([37.7749, -122.4194], 6);
        map.attributionControl.setPrefix(false);
    }
    map.invalidateSize();
    eraseLayers();
    addBaseLayer();
}

function fixDetails(f) {
    return [
        ['Time', clock(f.tst)], ['Received', f.received ? `${duration(f.received - f.tst)} later` : '—'],
        ['Device', f.device], ['Used on the map', f.used ? 'Yes' : 'No'], ['Accuracy', metres(f.acc)],
        ['Speed', speed(f.vel)], ['Altitude', metres(f.alt)], ['Battery', battery(f)],
        ['Connection', CONNECTIONS[f.conn] || f.conn || '—'], ['Mode', MODES[f.m] ?? '—'],
        ['Trigger', TRIGGERS[f.t] || f.t || '—'], ['Position', `${f.lat}, ${f.lon}`],
    ];
}

async function showFixes() {
    const token = ++mapRequest;
    $('progressBar').hidden = true;
    $('mapNote').textContent = 'Loading raw fixes…';
    try {
        const params = rangeParams();
        params.set('rows', '1');
        const { fixes, devices } = await getJSON(userPath('/fixes'), params);
        if (token !== mapRequest) return;
        const total = devices.reduce((n, d) => n + d.points, 0);
        if (!fixes.length) {
            hideLocations();
            $('mapNote').textContent = 'No fixes in this range.';
            return;
        }
        showMap();
        fixes.forEach(f => {
            const color = f.used ? EXPLORED_COLOR : FLIGHT_COLOR;
            L.circleMarker([f.lat, f.lon], { radius: 4, weight: 1, color, fillColor: color, fillOpacity: .6 })
                .bindPopup(() => {
                    const box = el('div');
                    fixDetails(f).forEach(([k, v]) => box.append(el('div', `${k}: ${v}`)));
                    return box;
                }).addTo(map);
        });
        map.fitBounds(fixes.map(f => [f.lat, f.lon]), { maxZoom: 16, padding: [20, 20] });

        const listed = fixes.slice(-FIX_TABLE_ROWS).reverse();
        const columns = listed.map(fixDetails);
        fillTable($('fixTable'), columns[0].map(([k]) => k), columns.map(c => c.map(([, v]) => v)));
        $('mapNote').textContent = 'Blue fixes are used on their map; orange ones are not, because they are '
            + 'inaccurate or another device was better that hour. '
            + (fixes.length < total ? `Showing the newest ${formatNumber(fixes.length, 0)} of ${formatNumber(total, 0)}. ` : '')
            + `The table lists the newest ${formatNumber(listed.length, 0)}. Click a fix for its details.`;
    } catch (err) {
        if (token === mapRequest) $('mapNote').textContent = `Couldn't load fixes: ${err.message}`;
    }
}

async function showTrack() {
    const token = ++mapRequest;
    $('fixTable').replaceChildren();
    $('mapNote').textContent = '';
    showMap();
    $('progressBar').hidden = false;
    resetProgressBar();
    setProgressBarNumSteps(1);
    try {
        const track = await fetchServerResult(userPath('/track'), new URLSearchParams(), 'loaded their map');
        if (token !== mapRequest) return;
        renderCachedBuffer(track.flights_buffer, 'red');
        renderFlightLines(track.flights);
        renderCachedBuffer(track.driving, 'blue');
        const { driving, flying, visited } = track.stats;
        $('mapNote').textContent = [
            `${formatMeasure(driving.distance_km / KM_PER_MI)} mi driven`,
            `${formatMeasure(flying.distance_km / KM_PER_MI)} mi flown (flights: ${track.flights.features.length})`,
            `${formatMeasure(driving.area_km2 / SQKM_PER_SQMI)} mi² explored`,
            `top speed ${speed(driving.max_vel_kmh)}`,
            `states: ${visited.us_state_names.join(', ') || 'none'}`,
            `countries: ${visited.country_names.join(', ') || 'none'}`,
            `first location ${clock(track.earliest_tst)}`, `last ${clock(track.latest_tst)}`,
        ].join(' · ');
        finishProgressBar('Same data as their own map');
    } catch (err) {
        if (token !== mapRequest) return;
        setProgressBarError();
        setProgressMessage(`Couldn't load their map: ${err.message}`);
    }
}

async function selectUser(name) {
    const token = ++generation;
    selected = users.find(u => u.username.toLowerCase() === name.toLowerCase())?.username ?? name;
    renderUserList();
    hideLocations();
    $('detail').hidden = true;
    $('emptyState').hidden = false;
    $('emptyState').textContent = 'Loading…';
    try {
        const user = await getJSON(userPath(''));
        if (token !== generation) return;
        renderUser(user);
        $('emptyState').hidden = true;
        $('detail').hidden = false;
        loadQuality(token);
    } catch (err) {
        if (token === generation) $('emptyState').textContent = `Couldn't load ${name}: ${err.message}`;
    }
}

function selectFromHash() {
    let name = window.location.hash.slice(1);
    try { name = decodeURIComponent(name); } catch (e) { /* malformed escape: use it as typed */ }
    if (name) selectUser(name);
}

function rangeChanged() {
    generation++;
    hideLocations();
    loadQuality(generation);
}

$('userSearch').addEventListener('input', renderUserList);
$('rangeDays').addEventListener('change', rangeChanged);
$('rangeEnd').addEventListener('change', rangeChanged);
$('showFixes').addEventListener('click', showFixes);
$('showTrack').addEventListener('click', showTrack);
$('reloadUser').addEventListener('click', () => loadUsers().then(() => selectUser(selected)));
window.addEventListener('hashchange', selectFromHash);
loadUsers().then(selectFromHash);
