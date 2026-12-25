// Paste into the browser console on https://photos.google.com while signed in.
// Uses the site's undocumented listing endpoint; request and field positions
// come from https://github.com/xob0t/Google-Photos-Toolkit (MIT).
(async () => {
  const LIST_RPC = 'lcxiM';
  const LIBRARY_AND_ARCHIVE = 3;
  const PAGE_SIZE = 500;
  const PAUSE_MS = 400;
  const MAX_ATTEMPTS = 4;
  const GEO_FIELD = 129168200;
  const SHARED_BY_OTHERS_FLAG = 27;

  const site = window.WIZ_global_data;
  if (location.hostname !== 'photos.google.com' || !site?.SNlM0e) {
    console.error('Run this on photos.google.com while signed in.');
    return;
  }

  const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

  async function requestPage(pageId, before) {
    const payload = JSON.stringify([pageId, before, PAGE_SIZE, null, 1, LIBRARY_AND_ARCHIVE]);
    const query = new URLSearchParams({
      rpcids: LIST_RPC,
      'source-path': location.pathname,
      'f.sid': site.FdrFJe,
      bl: site.cfb2h,
      pageId: 'none',
      rt: 'c',
    });
    const response = await fetch(`https://photos.google.com${site.eptZe}data/batchexecute?${query}`, {
      method: 'POST',
      credentials: 'include',
      headers: { 'content-type': 'application/x-www-form-urlencoded;charset=UTF-8' },
      body: new URLSearchParams({
        'f.req': JSON.stringify([[[LIST_RPC, payload, null, 'generic']]]),
        at: site.SNlM0e,
      }).toString(),
      signal: AbortSignal.timeout(60000),
    });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const line = (await response.text()).split('\n').find((l) => l.includes('wrb.fr'));
    const body = line && JSON.parse(line)[0]?.[2];
    if (!body) throw new Error('Google returned no listing data');
    return JSON.parse(body);
  }

  async function fetchPage(pageId, before) {
    for (let attempt = 1; ; attempt++) {
      try {
        return await requestPage(pageId, before);
      } catch (error) {
        if (attempt === MAX_ATTEMPTS) throw error;
        console.warn(`${error.message}; retrying`);
        await sleep(2000 * attempt);
      }
    }
  }

  function readCoordinates(raw) {
    if (!Array.isArray(raw) || !raw.slice(0, 2).every(Number.isFinite) || raw.length < 2) return null;
    // Whole numbers are degrees x 1e7.
    const scale = raw.slice(0, 2).every(Number.isInteger) ? 1e7 : 1;
    const lat = raw[0] / scale;
    const lon = raw[1] / scale;
    if (Math.abs(lat) > 90 || Math.abs(lon) > 180) return null;
    return { lat, lon };
  }

  const photos = [];
  const years = {};
  let total = 0;
  let unreadable = 0;
  let unreadableSample = null;

  function addItem(item) {
    const taken = Number(item?.[2]);
    if (item?.[2] == null || !Number.isFinite(taken)) return;
    total++;
    const offset = Number(item[4]) || 0;
    const year = new Date(taken + offset).getUTCFullYear();
    const row = (years[year] ??= { items: 0, withLocation: 0, fromOthers: 0 });
    row.items++;

    const geo = item.at(-1)?.[GEO_FIELD]?.[1];
    if (geo?.[0] == null || (geo[0][0] === 0 && geo[0][1] === 0)) return;
    const coordinates = readCoordinates(geo[0]);
    if (!coordinates) {
      unreadable++;
      unreadableSample ??= geo[0];
      return;
    }
    const owned = !(item[7] ?? []).some((f) => Array.isArray(f) && f.includes(SHARED_BY_OTHERS_FLAG));
    row.withLocation++;
    if (!owned) row.fromOthers++;
    photos.push({
      taken_ms: taken,
      utc_offset_ms: offset,
      ...coordinates,
      place: geo[4]?.[0]?.[1]?.[0]?.[0] ?? null,
      owned,
    });
  }

  let complete = false;
  try {
    const seen = new Set();
    let pageId = null;
    let before = null;
    do {
      const page = await fetchPage(pageId, before);
      const items = page?.[0] ?? [];
      items.forEach(addItem);
      if (items.length && Number(page[2])) before = Number(page[2]) - 1;
      pageId = page?.[1] || null;
      if (pageId && seen.has(pageId)) throw new Error('Google repeated a page');
      seen.add(pageId);
      const oldest = items.length ? new Date(Number(items.at(-1)[2])).toISOString().slice(0, 10) : '';
      console.log(`${total} items read, ${photos.length} with a location ${oldest}`);
      if (pageId) await sleep(PAUSE_MS);
    } while (pageId);
    complete = true;
  } catch (error) {
    console.error('Stopped early; saving what was read so far.', error);
  }

  console.table(years);
  console.log('Check that these places match their coordinates:');
  console.table(photos.filter((p) => p.place).slice(0, 5).map(({ lat, lon, place }) => ({ lat, lon, place })));
  if (unreadable) console.warn(`${unreadable} locations were in an unknown format, e.g.`, JSON.stringify(unreadableSample));
  if (!photos.length) {
    console.error('No locations found, so no file was saved.');
    return;
  }

  const file = new Blob([JSON.stringify({ format: 'whib-google-photos', version: 1, complete, photos })], {
    type: 'application/json',
  });
  const link = document.createElement('a');
  link.href = URL.createObjectURL(file);
  link.download = 'google-photos-locations.json';
  link.click();
  console.log(`${complete ? 'Done' : 'INCOMPLETE'}: ${photos.length} locations saved to google-photos-locations.json`);
})();
