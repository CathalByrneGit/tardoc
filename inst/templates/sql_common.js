// Shared by analytics.html and wasm_analytics.html, spliced into each page's
// module script after `let conn`. Needs `conn`, `exec` and `runCustom` from the
// page; defines the SQL editor, SQL quoting and the result table.

// The DuckDB-WASM build both pages run. 1.33.1-dev129.0 carries DuckDB 2.0.1:
// the engine the R package runs (Quack only speaks between matching engines),
// and one on which the `markdown` and `sitting_duck` community extensions work
// in the browser. The newest stable build (1.32.0, engine 1.4.3) has neither
// quack authentication nor working community extensions. It is a prerelease,
// pinned exactly so it cannot drift.
const WASM_VERSION = '1.33.1-dev129.0';
// The editor is Ace when it loads, and the plain textarea when it does not
// (offline, or the CDN blocked): everything reads and writes through these two.
let aceEd = null;
const sqlGet = () => (aceEd ? aceEd.getValue() : document.getElementById('sql-ed').value).trim();
const sqlSet = s => { if (aceEd) { aceEd.setValue(s, 1); } else document.getElementById('sql-ed').value = s; };
const insertSql = t => { if (aceEd) { aceEd.insert(t); aceEd.focus(); } else { const el=document.getElementById('sql-ed'); el.value += t; el.focus(); } };
// A string literal for SQL: quotes doubled, which is the only escape SQL has.
// (A backslash, as used before, does not escape anything and let a quote
// through into the statement.)
const sqlStr = v => "'" + String(v).split("'").join("''") + "'";
const escH = v => String(v).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');
const STATUS_CLASS = {uptodate:'ok', errored:'err', outdated:'warn'};
// The database keeps tardoc's raw status words; show the ones the viewer uses.
const STATUS_LABEL = {uptodate:'Up-to-date', errored:'Errored', outdated:'Outdated', unbuilt:'Not built'};
function tbl(cols,rows,max=500) {
  let h='<div style="overflow:auto;max-height:100%"><table><thead><tr>'+cols.map(c=>`<th>${escH(c)}</th>`).join('')+'</tr></thead><tbody>';
  rows.slice(0,max).forEach(r=>{
    h+='<tr>'+cols.map(c=>{
      const raw=r[c];
      // A long list (an embedding is 256 floats) is a summary, not a wall of numbers.
      const isList = raw!=null && typeof raw==='object' && typeof raw.length==='number' && raw.length>12;
      const v = isList ? `[${raw.length} values]` : (raw==null?'':String(raw));
      if(isList){ const head=Array.from(raw).slice(0,6).map(x=>typeof x==='number'?x.toFixed(3):x).join(', ');
        return `<td class="list" title="${escH(head)}, ...">${escH(v)}</td>`; }
      if(c==='status' && v){ return `<td><span class="badge ${STATUS_CLASS[v]||'na'}" title="${escH(v)}">${escH(STATUS_LABEL[v]||v)}</span></td>`; }
      const num = v!=='' && /^-?\d+(\.\d+)?$/.test(v);
      return `<td${num?' class="num"':''} title="${escH(v)}">${escH(v)}</td>`;
    }).join('')+'</tr>';
  });
  if(rows.length>max) h+=`<tr><td colspan="${cols.length}" style="color:#9ca3af;text-align:center;padding:6px">&hellip;${rows.length-max} more</td></tr>`;
  return h+'</tbody></table></div>';
}

// Rows of a query result as plain objects. Timestamps and dates arrive from
// Arrow as epoch milliseconds, which is not what anyone wants to read.
function resultRows(r) {
  const fields = r.schema.fields;
  const kind = fields.map(f => /^Timestamp/.test(String(f.type)) ? 'ts' : /^Date/.test(String(f.type)) ? 'date' : '');
  return r.toArray().map(x => Object.fromEntries(fields.map((f, i) => {
    let v = x[f.name];
    if (v != null && kind[i]) {
      const d = new Date(Number(v));
      if (!isNaN(d)) v = d.toISOString().replace('T', ' ').slice(0, kind[i] === 'date' ? 10 : 19);
    }
    return [f.name, v];
  })));
}

// ---- SQL editor ------------------------------------------------------------
// Ace (cdnjs, pinned, with integrity hashes): syntax colouring, line numbers,
// bracket matching and a completion popup. If it cannot load -- offline, or the
// CDN blocked -- the plain textarea above keeps working, so nothing depends on it.
const ACE_BASE = 'https://cdnjs.cloudflare.com/ajax/libs/ace/1.45.2/';
const ACE_CORE = ['ace.min.js', 'sha384-tsCy4HuoyScWQNwmfWXbU0bsK3d5MzM8iMMBxPKtk281lcEQbi4mPmF0lf6QzW3s'];
const ACE_MORE = [
  ['mode-sql.min.js',           'sha384-1oZjryfJJCS6WVtfz96aYciWpEq09NOfRf1feDP408l/adUTAtoRfgYDlQLCiorI'],
  ['ext-language_tools.min.js', 'sha384-UDaKs2rADv5JAQdkTHz9mub2NiEF3vXgSeC68gW6Dhk3W6Bo5ECCjoN/+im0qEeO'],
  ['theme-one_dark.min.js',     'sha384-GrEGvjFNfhRs/zU0UvPQvA/yZHMea9S4u947s+T9hIqXZtf99euBO/BWuFO/P7CA']
];
function loadScript(file, integrity) {
  return new Promise((resolve, reject) => {
    const el = document.createElement('script');
    el.src = ACE_BASE + file; el.integrity = integrity;
    el.crossOrigin = 'anonymous'; el.referrerPolicy = 'no-referrer';
    el.onload = resolve; el.onerror = () => reject(new Error('could not load ' + file));
    document.head.appendChild(el);
  });
}

// Completion: DuckDB's own `autocomplete` extension (sql_auto_complete) knows the
// grammar, so it suggests keywords, functions and the attached catalog's tables
// in context; the schema read from the catalog adds every table and column.
let acAvailable = false, schemaItems = [];
async function loadCompletionData() {
  try { await conn.query('LOAD autocomplete;'); acAvailable = true; }
  catch { try { await conn.query('INSTALL autocomplete; LOAD autocomplete;'); acAvailable = true; } catch {} }
  try {
    const r = await conn.query(`SELECT table_name, column_name, data_type FROM duckdb_columns()
      WHERE database_name = current_database() AND schema_name = 'main' AND NOT internal
      AND table_name NOT LIKE '\\_%' ESCAPE '\\' ORDER BY table_name, column_index`);
    schemaItems = r.toArray().map(x => ({ t: String(x.table_name), c: String(x.column_name), d: String(x.data_type) }));
  } catch {}
}

const dbCompleter = {
  getCompletions: async function (editor, session, pos, prefix, callback) {
    const out = [], seen = new Map();
    // A catalog-aware label ("table", "targets · VARCHAR") beats the generic
    // "name" DuckDB gives the same word.
    const add = (item) => {
      const k = item.value.toLowerCase(), have = seen.get(k);
      if (!have) { seen.set(k, item); out.push(item); }
      else if (have.meta === 'name' && item.meta !== 'name') have.meta = item.meta;
    };
    if (acAvailable) {
      try {
        const text = session.getTextRange({ start: { row: 0, column: 0 }, end: pos });
        const r = await conn.query(`SELECT suggestion FROM sql_auto_complete(${sqlStr(text)}) LIMIT 60`);
        r.toArray().forEach((row, i) => {
          const v = String(row.suggestion);
          add({ caption: v, value: v, score: 1000 - i,
                meta: /^[A-Z_ ]+$/.test(v) ? 'keyword' : 'name' });
        });
      } catch {}
    }
    // After FROM / JOIN a table is wanted, not a column.
    const before = session.getTextRange({ start: { row: 0, column: 0 }, end: pos });
    const wantTable = /\b(from|join|into|update|table)\s+[\w.]*$/i.test(before);
    const tables = new Set();
    schemaItems.forEach(x => {
      if (!tables.has(x.t)) { tables.add(x.t); add({ caption: x.t, value: x.t, meta: 'table', score: 600 }); }
      if (!wantTable) add({ caption: x.c, value: x.c, meta: x.t + ' · ' + x.d, score: 500 });
    });
    callback(null, out);
  }
};

const HIST_KEY = 'tardoc.sqlhistory';
let histPos = -1;
const loadHist = () => { try { return JSON.parse(localStorage.getItem(HIST_KEY) || '[]'); } catch { return []; } };
function rememberQuery(q) {
  try {
    const h = loadHist().filter(x => x !== q); h.unshift(q);
    localStorage.setItem(HIST_KEY, JSON.stringify(h.slice(0, 30)));
  } catch {}
  histPos = -1;
}
function recallQuery(dir) {
  const h = loadHist(); if (!h.length) return;
  histPos = Math.max(0, Math.min(h.length - 1, histPos + dir));
  sqlSet(h[histPos]);
}

async function initEditor() {
  try {
    await loadScript(...ACE_CORE);
    await Promise.all(ACE_MORE.map(f => loadScript(...f)));
    await loadCompletionData();
    ace.config.set('basePath', ACE_BASE);
    const host = document.getElementById('sql-cm'), box = document.getElementById('sql-ed');
    const start = box.value;
    host.style.display = ''; box.style.display = 'none';
    const ed = ace.edit(host, {
      mode: 'ace/mode/sql', theme: 'ace/theme/one_dark',
      showPrintMargin: false, highlightActiveLine: true, useWorker: false,
      tabSize: 2, useSoftTabs: true, wrap: true, minLines: 4, maxLines: 16,
      fontFamily: '"SF Mono",Monaco,Menlo,Consolas,monospace',
      placeholder: 'SELECT * FROM targets LIMIT 10;   -- Ctrl+Enter to run',
      enableBasicAutocompletion: true, enableLiveAutocompletion: true,
      liveAutocompletionDelay: 150, liveAutocompletionThreshold: 1
    });
    ed.completers = [dbCompleter];
    ed.setValue(start, 1);
    ed.commands.addCommand({ name: 'tardocRun', bindKey: { win: 'Ctrl-Enter', mac: 'Command-Enter' },
                             exec: () => runCustom() });
    ed.commands.addCommand({ name: 'tardocOlder', bindKey: { win: 'Alt-Up',   mac: 'Alt-Up' },
                             exec: () => recallQuery(1) });
    ed.commands.addCommand({ name: 'tardocNewer', bindKey: { win: 'Alt-Down', mac: 'Alt-Down' },
                             exec: () => recallQuery(-1) });
    aceEd = ed;

    const tables = [...new Set(schemaItems.map(x => x.t))];
    document.getElementById('ed-tables').innerHTML =
      tables.map(t => `<code onclick="insertSql('${escH(t)}')" title="Insert ${escH(t)}">${escH(t)}</code>`).join('');
    document.getElementById('ed-status').textContent =
      acAvailable ? 'completion: DuckDB' : 'completion: schema';
  } catch (e) {
    console.warn('SQL editor unavailable, using the plain box:', e);
    document.getElementById('sql-cm').style.display = 'none';
    document.getElementById('sql-ed').style.display = '';
    aceEd = null;
  }
}

