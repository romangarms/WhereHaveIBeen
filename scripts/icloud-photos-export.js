#!/usr/bin/osascript -l JavaScript
// Saves photo times and coordinates from this Mac's Photos library, in the
// format google-photos-export.js uses. Run it in Terminal:
//
//   osascript -l JavaScript icloud-photos-export.js [Other.photoslibrary]
//
// Written for osascript because macOS ships it and sqlite3, but not Python.
ObjC.import('Foundation');

const OUTPUT = 'icloud-photos-locations.json';
// Photos counts seconds from 2001-01-01 UTC.
const APPLE_EPOCH_S = 978307200;
// Messages and AirDrop: the location is where the sender was.
const RECEIVED_VIA = ['com.apple.MobileSMS', 'com.apple.camera.CameraMessagesApp', 'com.apple.sharingd'];

const app = Application.currentApplication();
app.includeStandardAdditions = true;

const quote = (s) => `'${s.replace(/'/g, `'\\''`)}'`;
const exists = (path) => $.NSFileManager.defaultManager.fileExistsAtPath(path);
const absolute = (path) => ObjC.unwrap($(path).stringByStandardizingPath);

function writeText(path, text) {
  if (!$(text).writeToFileAtomicallyEncodingError(path, true, $.NSUTF8StringEncoding, null)) {
    throw new Error(`Could not write ${path}`);
  }
}

function openLibrary(library) {
  const path = `${library}/database/Photos.sqlite`;
  // Without a -wal file, a plain read-only open would have to create one inside the library.
  const mode = exists(`${path}-wal`) ? 'mode=ro' : 'immutable=1';
  const uri = `file:${encodeURI(path).replace(/[?#]/g, encodeURIComponent)}?${mode}`;
  return (sql) => {
    let out;
    try {
      out = app.doShellScript(`/usr/bin/sqlite3 ${quote(uri)} ${quote(sql)}`);
    } catch (error) {
      throw new Error(`Could not read ${library}\n${error.message}\n`
        + 'If access was denied, turn on Terminal in System Settings > Privacy & Security > '
        + 'Full Disk Access, then reopen Terminal.');
    }
    return JSON.parse(out);
  };
}

// Table and column names differ between macOS versions.
function buildQuery(query) {
  const columns = (table) => query(`SELECT json_group_array(name) FROM pragma_table_info('${table}')`);
  const assetTable = ['ZASSET', 'ZGENERICASSET'].find((t) => columns(t).length);
  if (!assetTable) throw new Error('This version of the Photos library is not supported.');
  const asset = columns(assetTable);
  const extra = columns('ZADDITIONALASSETATTRIBUTES');

  const inLibrary = asset.includes('ZBUNDLESCOPE') ? 'a.ZBUNDLESCOPE = 0' : 'a.ZSAVEDASSETTYPE != 4';
  const source = ['ZIMPORTEDBYBUNDLEIDENTIFIER', 'ZCREATORBUNDLEID'].find((c) => extra.includes(c));
  const received = source
    ? `coalesce(x.${source}, '') IN (${RECEIVED_VIA.map((id) => `'${id}'`).join(', ')})`
    : '0';

  const link = columns('ZASSETCONTRIBUTOR').find((c) => /^Z\d*LIBRARYSCOPEASSETCONTRIBUTORS$/.test(c));
  const byOthers = link && asset.includes('ZLIBRARYSCOPE')
    ? `(a.ZLIBRARYSCOPE IS NOT NULL
        AND EXISTS (SELECT 1 FROM ZASSETCONTRIBUTOR c WHERE c.${link} = a.Z_PK)
        AND NOT EXISTS (SELECT 1 FROM ZASSETCONTRIBUTOR c
                        JOIN ZSHAREPARTICIPANT p ON p.Z_PK = c.ZPARTICIPANT
                        WHERE c.${link} = a.Z_PK AND p.ZISCURRENTUSER = 1))`
    : '0';

  // Photos stores a missing location as -180, -180.
  return `SELECT json_group_array(json_array(
            CAST(round((a.ZDATECREATED + ${APPLE_EPOCH_S}) * 1000) AS INTEGER),
            coalesce(x.ZTIMEZONEOFFSET, 0) * 1000,
            a.ZLATITUDE, a.ZLONGITUDE, ${received} OR ${byOthers}))
          FROM ${assetTable} a
          LEFT JOIN ZADDITIONALASSETATTRIBUTES x ON x.ZASSET = a.Z_PK
          WHERE a.ZTRASHEDSTATE = 0 AND ${inLibrary} AND a.ZDATECREATED IS NOT NULL
            AND a.ZLATITUDE BETWEEN -90 AND 90 AND a.ZLONGITUDE BETWEEN -180 AND 180
            AND NOT (a.ZLATITUDE = 0 AND a.ZLONGITUDE = 0)`;
}

function summarize(photos) {
  const years = {};
  for (const p of photos) {
    const year = new Date(p.taken_ms + p.utc_offset_ms).getUTCFullYear();
    const row = (years[year] ??= { own: 0, others: 0 });
    row[p.owned ? 'own' : 'others']++;
  }
  return Object.entries(years).map(([year, { own, others }]) =>
    `  ${year}: ${own}${others ? ` (+${others} from other people, ignored on import)` : ''}`);
}

function run(argv) {
  const home = ObjC.unwrap($.NSHomeDirectory());
  const library = argv.length ? absolute(argv[0]) : `${home}/Pictures/Photos Library.photoslibrary`;
  if (!exists(library)) {
    throw new Error(`No Photos library at ${library}. Pass its path, or drag it into the Terminal window.`);
  }

  const query = openLibrary(library);
  const photos = query(buildQuery(query)).map(([taken_ms, utc_offset_ms, lat, lon, others]) => (
    { taken_ms, utc_offset_ms, lat, lon, place: null, owned: !others }));
  if (!photos.length) throw new Error('No photos with a location were found, so no file was saved.');

  const output = `${home}/Downloads/${OUTPUT}`;
  writeText(output, JSON.stringify({ format: 'whib-google-photos', version: 1, complete: true, photos }));
  return [...summarize(photos), `Saved ${photos.length} locations to ${output}`].join('\n');
}
