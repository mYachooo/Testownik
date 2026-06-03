# build_testownik.ps1

$folder  = "C:\Users\A270704\Desktop\Checker\Testownik"
$outHtml = "$folder\testownik.html"
$outCsv  = "$folder\pytania.csv"

$srcFiles = Get-ChildItem $folder -Filter "*.html" |
    Where-Object { $_.Name -match "kwalifikacje" -and $_.Name -notlike "testownik*" } |
    Sort-Object Name

Write-Host "Znaleziono $($srcFiles.Count) plikow zrodlowych"

function Strip-Html($text) {
    $text -replace '<[^>]+>', '' -replace '\s+', ' ' -replace '&nbsp;', ' ' -replace '&amp;', '&' |
        ForEach-Object { $_.Trim() }
}
function Make-Key($plain) {
    $plain.ToLower().Substring(0, [Math]::Min(120, $plain.Length))
}

# keyToData    = pierwsza wersja pytania (do PYTANIA[])
# keyToFirst   = {sesja, numer} pierwszego wystapienia
# allOccurr    = wszystkie wystapienia (do DUPLIKATY + CSV)
$keyToData   = [System.Collections.Generic.Dictionary[string,object]]::new()
$keyToFirst  = [System.Collections.Generic.Dictionary[string,object]]::new()
$allOccurr   = [System.Collections.Generic.Dictionary[string,System.Collections.Generic.List[object]]]::new()
$insertOrder = [System.Collections.Generic.List[string]]::new()

foreach ($file in $srcFiles) {
    $html    = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
    $srcName = $file.Name -replace ' - kwalifikacje w zawodzie\.html', ''
    $chunks  = $html -split '(?=<li class="wpProQuiz_listItem")'
    $chunks  = $chunks | Where-Object { $_ -match 'wpProQuiz_listItem' }

    foreach ($chunk in $chunks) {
        $numM  = [regex]::Match($chunk, 'Pytanie <span>(\d+)</span>')
        $num   = if ($numM.Success) { [int]$numM.Groups[1].Value } else { 0 }

        $txtM  = [regex]::Match($chunk, '(?s)<div class="wpProQuiz_question_text">(.*?)</div>')
        $qText = if ($txtM.Success) { $txtM.Groups[1].Value.Trim() } else { "" }
        $plain = Strip-Html $qText
        $key   = Make-Key $plain

        $ansMatches = [regex]::Matches($chunk,
            '(?s)<li class="(wpProQuiz_questionListItem[^"]*)"[^>]*data-pos="(\d+)"[^>]*>.*?<input[^>]*>\s*(.*?)\s*</label>')
        $answers = @()
        foreach ($am in $ansMatches) {
            $pos     = [int]$am.Groups[2].Value
            $text    = $am.Groups[3].Value.Trim()
            $correct = $am.Groups[1].Value -match 'wpProQuiz_answerCorrect'
            $answers += [PSCustomObject]@{ pos=$pos; text=$text; correct=$correct }
        }
        $answers = $answers | Sort-Object pos
        if ($answers.Count -lt 2) { continue }

        # Rejestruj wystapienie (zawsze)
        if (-not $allOccurr.ContainsKey($key)) {
            $allOccurr[$key] = [System.Collections.Generic.List[object]]::new()
        }
        $allOccurr[$key].Add([PSCustomObject]@{ sesja=$srcName; numer=$num })

        # Pierwsze wystapienie -> dodaj do bazy pytan
        if (-not $keyToData.ContainsKey($key)) {
            $keyToData[$key]  = [PSCustomObject]@{ qText=$qText; plain=$plain; answers=$answers }
            $keyToFirst[$key] = [PSCustomObject]@{ sesja=$srcName; numer=$num }
            $insertOrder.Add($key)
        }
    }
}

$totalUnique = $insertOrder.Count
$totalDups   = ($allOccurr.Values | Where-Object { $_.Count -gt 1 }).Count
Write-Host "Unikalne pytania: $totalUnique | Z duplikatami: $totalDups"

# ===================== CSV =====================
$csvLines = [System.Collections.Generic.List[string]]::new()
$csvLines.Add('"Lp";"Treść pytania";"Odpowiedź A";"Odpowiedź B";"Odpowiedź C";"Odpowiedź D";"Poprawna";"Sesja (1. wyst.)";"Nr pyt.";"Liczba wystąpień";"Wszystkie sesje"')
$lp = 1
foreach ($key in $insertOrder) {
    $d       = $keyToData[$key]
    $f       = $keyToFirst[$key]
    $occs    = $allOccurr[$key]
    $labels  = @('A','B','C','D')
    $abcd    = @('','','','')
    $popraw  = ''
    $i = 0
    foreach ($a in $d.answers) {
        if ($i -lt 4) {
            $abcd[$i] = $a.text -replace '"', '""'
            if ($a.correct) { $popraw = $labels[$i] }
            $i++
        }
    }
    $allSesje = ($occs | ForEach-Object { "$($_.sesja):$($_.numer)" }) -join ' | '
    $tresc    = $d.plain.Substring(0, [Math]::Min(150, $d.plain.Length)) -replace '"', '""'
    $csvLines.Add("`"$lp`";`"$tresc`";`"$($abcd[0])`";`"$($abcd[1])`";`"$($abcd[2])`";`"$($abcd[3])`";`"$popraw`";`"$($f.sesja)`";`"$($f.numer)`";`"$($occs.Count)`";`"$allSesje`"")
    $lp++
}
[System.IO.File]::WriteAllText($outCsv, ($csvLines -join "`r`n"), [System.Text.Encoding]::UTF8)
Write-Host "CSV zapisany: $outCsv"

# ===================== JS data =====================
# PYTANIA
$jsLines = [System.Collections.Generic.List[string]]::new()
$jsLines.Add("const PYTANIA = [")
foreach ($key in $insertOrder) {
    $d    = $keyToData[$key]
    $f    = $keyToFirst[$key]
    $qEsc = $d.qText -replace '\\','\\' -replace '"','\"' -replace "`r`n",'\n' -replace "`n",'\n' -replace "`r",'\n'
    $sEsc = $f.sesja -replace '"','\"'
    $jsLines.Add("  { zrodlo:`"$sEsc`", numer:$($f.numer), pytanie:`"$qEsc`", odpowiedzi:[")
    $i = 0
    foreach ($a in $d.answers) {
        $aEsc = $a.text -replace '\\','\\' -replace '"','\"'
        $cor  = if ($a.correct) {"true"} else {"false"}
        $jsLines.Add("    {tekst:`"$aEsc`",poprawna:$cor},")
        $i++; if ($i -ge 4) { break }
    }
    $jsLines.Add("  ]},")
}
$jsLines.Add("];")

# DUPLIKATY
$jsLines.Add("const DUPLIKATY = [")
foreach ($key in $insertOrder) {
    $occs = $allOccurr[$key]
    if ($occs.Count -lt 2) { continue }
    $d     = $keyToData[$key]
    $trunc = $d.plain.Substring(0, [Math]::Min(90, $d.plain.Length)) -replace '\\','\\' -replace '"','\"'
    $jsLines.Add("  { pytanie:`"$trunc`", wystapienia:[")
    foreach ($o in $occs) {
        $sEsc = $o.sesja -replace '"','\"'
        $jsLines.Add("    {sesja:`"$sEsc`",numer:$($o.numer)},")
    }
    $jsLines.Add("  ]},")
}
$jsLines.Add("];")
$jsData = $jsLines -join "`n"

# ===================== HTML =====================
$part1 = @'
<!DOCTYPE html>
<html lang="pl">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Testownik R3</title>
<style>
* { box-sizing: border-box; margin: 0; padding: 0; }
body { font-family: 'Segoe UI', Arial, sans-serif; background: #f0f4f8; min-height: 100vh; }

/* EKRANY */
#ekran-start, #ekran-quiz, #ekran-koniec { max-width: 860px; margin: 0 auto; padding: 20px; }
#ekran-start  { text-align: center; padding-top: 50px; }
#ekran-koniec { text-align: center; padding-top: 60px; }

/* START */
#ekran-start h1 { font-size: 2rem; color: #1a365d; margin-bottom: 6px; }
#ekran-start > p { color: #4a5568; margin-bottom: 22px; font-size: 1rem; }
.start-form { background: #fff; border-radius: 12px; padding: 24px 28px;
  box-shadow: 0 2px 12px rgba(0,0,0,.08); display: inline-block;
  text-align: left; min-width: 340px; margin-bottom: 18px; }
.start-form label { display: block; font-size: .88rem; color: #4a5568; margin-bottom: 4px; margin-top: 14px; }
.start-form label:first-child { margin-top: 0; }
.start-form input[type=number] { width: 100%; padding: 8px 12px; border: 2px solid #e2e8f0;
  border-radius: 6px; font-size: 1rem; color: #2d3748; }
.start-form input[type=number]:focus { outline: none; border-color: #2b6cb0; }
.info-box { background: #ebf4ff; border-left: 3px solid #2b6cb0; border-radius: 6px;
  padding: 10px 14px; font-size: .82rem; color: #2c5282; margin-top: 14px; line-height: 1.5; }
.btn-row { display: flex; gap: 10px; justify-content: center; flex-wrap: wrap; margin-top: 4px; }
.btn-start { background: #2b6cb0; color: #fff; border: none; padding: 12px 40px;
  font-size: 1rem; border-radius: 8px; cursor: pointer; }
.btn-start:hover { background: #2c5282; }
.btn-dups { background: #fff; color: #744210; border: 2px solid #d69e2e;
  padding: 12px 22px; font-size: 1rem; border-radius: 8px; cursor: pointer; }
.btn-dups:hover { background: #fefcbf; }
.btn-csv { background: #fff; color: #276749; border: 2px solid #38a169;
  padding: 12px 22px; font-size: 1rem; border-radius: 8px; cursor: pointer; }
.btn-csv:hover { background: #f0fff4; }

/* QUIZ TOP BAR */
.top-bar { background: #fff; border-radius: 10px; padding: 10px 16px;
  box-shadow: 0 1px 6px rgba(0,0,0,.07); margin-bottom: 14px;
  display: flex; align-items: center; gap: 14px; flex-wrap: wrap; }
.pasek-wrap { flex: 1; min-width: 120px; }
.pasek-bg   { background: #e2e8f0; border-radius: 999px; height: 7px; }
.pasek-fill { background: #38a169; height: 7px; border-radius: 999px; transition: width .4s; }
.lbl-opanowane { font-size: .8rem; color: #718096; margin-top: 3px; }
.lbl-kolejka   { font-size: .8rem; color: #718096; white-space: nowrap; }
.lbl-meta      { font-size: .78rem; color: #a0aec0; text-align: right; white-space: nowrap; }

/* KARTA */
.karta { background: #fff; border-radius: 12px; padding: 26px;
  box-shadow: 0 2px 12px rgba(0,0,0,.08); margin-bottom: 16px; }
.tresc-pytania { font-size: 1.05rem; color: #1a202c; line-height: 1.65; }
.tresc-pytania img { max-width: 100%; height: auto; margin-top: 12px; border-radius: 6px; display: block; }
.tresc-pytania p { margin-bottom: 6px; }
.odpowiedzi { display: flex; flex-direction: column; gap: 9px; margin-top: 18px; }
.btn-odp { display: flex; align-items: center; gap: 12px; background: #f7fafc;
  border: 2px solid #e2e8f0; border-radius: 8px; padding: 11px 15px; cursor: pointer;
  font-size: 1rem; color: #2d3748; text-align: left; width: 100%;
  transition: border-color .15s, background .15s; }
.btn-odp:hover:not(:disabled) { border-color: #2b6cb0; background: #ebf4ff; }
.litera { min-width: 30px; height: 30px; border-radius: 50%; background: #e2e8f0;
  display: flex; align-items: center; justify-content: center;
  font-weight: 700; font-size: .85rem; color: #4a5568; flex-shrink: 0; }
.btn-odp.poprawna { border-color: #38a169; background: #f0fff4; }
.btn-odp.poprawna .litera { background: #38a169; color: #fff; }
.btn-odp.zla      { border-color: #e53e3e; background: #fff5f5; }
.btn-odp.zla .litera { background: #e53e3e; color: #fff; }
.btn-odp:disabled { cursor: default; }
.feedback { margin-top: 13px; font-weight: 600; font-size: .98rem; padding: 10px 14px; border-radius: 6px; }
.feedback.ok  { background: #f0fff4; color: #276749; }
.feedback.nok { background: #fff5f5; color: #9b2c2c; }
.wraca-info   { font-size: .82rem; color: #9b2c2c; margin-top: 4px; }
.nav { display: flex; justify-content: flex-end; margin-top: 6px; }
.btn-dalej { background: #2b6cb0; color: #fff; border: none; padding: 10px 28px;
  border-radius: 8px; font-size: 1rem; cursor: pointer; }
.btn-dalej:disabled { background: #a0aec0; cursor: default; }

/* KONIEC */
.kolko { width: 150px; height: 150px; border-radius: 50%; border: 8px solid #38a169;
  display: inline-flex; flex-direction: column; align-items: center; justify-content: center; margin-bottom: 20px; }
.kolko-liczba { font-size: 2.4rem; font-weight: 700; color: #38a169; }
.kolko-sub    { font-size: .9rem; color: #718096; }
#ekran-koniec h2 { color: #276749; margin-bottom: 10px; }
#ekran-koniec p  { color: #4a5568; margin-bottom: 24px; }
.btn-restart { background: #2b6cb0; color: #fff; border: none; padding: 12px 32px;
  font-size: 1rem; border-radius: 8px; cursor: pointer; }

/* MODAL DUPLIKATOW */
.modal-overlay { position: fixed; inset: 0; background: rgba(0,0,0,.5);
  display: flex; align-items: flex-start; justify-content: center;
  z-index: 1000; padding: 30px 10px; overflow-y: auto; }
.modal-box { background: #fff; border-radius: 14px; width: 100%; max-width: 980px;
  box-shadow: 0 8px 40px rgba(0,0,0,.25); padding: 28px; }
.modal-header { display: flex; justify-content: space-between; align-items: center; margin-bottom: 16px; }
.modal-header h2 { font-size: 1.2rem; color: #1a365d; }
.btn-zamknij { background: none; border: none; font-size: 1.5rem; cursor: pointer; color: #718096; padding: 0 4px; }
.modal-search { width: 100%; padding: 9px 14px; border: 2px solid #e2e8f0; border-radius: 8px;
  font-size: .95rem; margin-bottom: 16px; }
.modal-search:focus { outline: none; border-color: #2b6cb0; }
.modal-stats { font-size: .85rem; color: #718096; margin-bottom: 12px; }
.dup-table { width: 100%; border-collapse: collapse; font-size: .88rem; }
.dup-table th { background: #f7fafc; color: #4a5568; font-weight: 600;
  padding: 9px 12px; text-align: left; border-bottom: 2px solid #e2e8f0; position: sticky; top: 0; }
.dup-table td { padding: 9px 12px; border-bottom: 1px solid #f0f0f0; vertical-align: top; }
.dup-table tr:hover td { background: #f7fafc; }
.badge-sesja { display: inline-block; background: #ebf4ff; color: #2c5282;
  border-radius: 4px; padding: 2px 7px; font-size: .78rem; margin: 2px 3px 2px 0; white-space: nowrap; }
.badge-count { display: inline-block; background: #744210; color: #fff;
  border-radius: 999px; padding: 1px 8px; font-size: .78rem; font-weight: 700; margin-left: 4px; }
.badge-count.c2 { background: #c05621; }
.badge-count.c3 { background: #9b2c2c; }
.hidden { display: none !important; }
</style>
</head>
<body>

<!-- ===== START ===== -->
<div id="ekran-start">
  <h1>Testownik R3</h1>
  <p id="stat-pytania">Ladowanie...</p>

  <div class="start-form">
    <label for="inp-n">Ile razy kazde pytanie ma sie pojawic na start?</label>
    <input type="number" id="inp-n" value="2" min="1" max="20">
    <label for="inp-x">O ile powtorzen zwiekszyc pytanie po blednej odpowiedzi?</label>
    <input type="number" id="inp-x" value="2" min="1" max="10">
    <div class="info-box">
      Pytania z bledna odpowiedzia wracaja do kolejki.<br>
      Sesja konczy sie gdy poprawnie odpowiesz na wszystkie pytania wymagana liczbe razy.
    </div>
  </div>

  <br>
  <div class="btn-row">
    <button class="btn-start" onclick="startQuiz()">Rozpocznij sesje</button>
    <button class="btn-dups" onclick="pokazDuplikaty()">&#128203; Duplikaty (<span id="lbl-dup-count">0</span>)</button>
    <button class="btn-csv" onclick="pobierzCsv()">&#128196; Pobierz CSV</button>
  </div>
</div>

<!-- ===== QUIZ ===== -->
<div id="ekran-quiz" style="display:none">
  <div class="top-bar">
    <div class="pasek-wrap">
      <div class="pasek-bg"><div class="pasek-fill" id="pasek" style="width:0%"></div></div>
      <div class="lbl-opanowane" id="lbl-opanowane">Opanowane: 0 / 0</div>
    </div>
    <div class="lbl-kolejka" id="lbl-kolejka">Kolejka: 0</div>
    <div class="lbl-meta" id="lbl-meta"></div>
  </div>
  <div class="karta">
    <div class="tresc-pytania" id="tresc-pyt"></div>
    <div class="odpowiedzi" id="odp-lista"></div>
    <div id="feedback" class="feedback" style="display:none"></div>
    <div id="wraca-info" class="wraca-info" style="display:none"></div>
  </div>
  <div class="nav">
    <button class="btn-dalej" id="btn-dalej" onclick="nastepne()" disabled>Dalej &rarr;</button>
  </div>
</div>

<!-- ===== KONIEC ===== -->
<div id="ekran-koniec" style="display:none">
  <div class="kolko">
    <span class="kolko-liczba" id="kon-liczba">0</span>
    <span class="kolko-sub">pytan</span>
  </div>
  <h2>Brawo! Sesja zakonczona!</h2>
  <p id="kon-opis"></p>
  <button class="btn-restart" onclick="restartStart()">Nowa sesja</button>
</div>

<!-- ===== MODAL DUPLIKATY ===== -->
<div id="modal-dup" class="modal-overlay hidden" onclick="if(event.target===this)zamknijModal()">
  <div class="modal-box">
    <div class="modal-header">
      <h2>Duplikaty pytan miedzy sesjami</h2>
      <button class="btn-zamknij" onclick="zamknijModal()">&times;</button>
    </div>
    <input class="modal-search" type="text" id="dup-search"
      placeholder="Szukaj w tresci pytania..." oninput="filtrujDuplikaty()">
    <div class="modal-stats" id="dup-stats"></div>
    <div style="overflow-x:auto">
      <table class="dup-table" id="dup-table">
        <thead>
          <tr>
            <th style="width:40px">#</th>
            <th>Treść pytania</th>
            <th style="width:80px; text-align:center">Sesje</th>
            <th>Wystąpienia (sesja : nr pytania)</th>
          </tr>
        </thead>
        <tbody id="dup-tbody"></tbody>
      </table>
    </div>
  </div>
</div>

<script>
'@

$part2 = @'

/* ========== DANE ========== */
let N = 2, X = 2;
let queue = [], mastered = new Set(), needPerQ = {}, gotPerQ = {};
let currentOdp = null, totalQuestions = 0;

window.onload = function() {
  totalQuestions = PYTANIA.length;
  var dupCount = DUPLIKATY.length;
  document.getElementById('stat-pytania').textContent =
    'Baza: ' + totalQuestions + ' unikalnych pytan z 12 sesji egzaminacyjnych';
  document.getElementById('lbl-dup-count').textContent = dupCount;
  budujTabeleDuplikatow();
};

/* ========== QUIZ ========== */
function shuffle(arr) {
  for (var i = arr.length - 1; i > 0; i--) {
    var j = Math.floor(Math.random() * (i + 1));
    var tmp = arr[i]; arr[i] = arr[j]; arr[j] = tmp;
  }
  return arr;
}

function startQuiz() {
  N = Math.max(1, parseInt(document.getElementById('inp-n').value) || 2);
  X = Math.max(1, parseInt(document.getElementById('inp-x').value) || 2);
  queue = []; mastered = new Set(); needPerQ = {}; gotPerQ = {};
  PYTANIA.forEach(function(_, i) {
    needPerQ[i] = N; gotPerQ[i] = 0;
    for (var r = 0; r < N; r++) queue.push(i);
  });
  shuffle(queue);
  document.getElementById('ekran-start').style.display = 'none';
  document.getElementById('ekran-quiz').style.display  = '';
  pokazPytanie();
}

function pokazPytanie() {
  if (queue.length === 0) { pokazKoniec(); return; }
  var qi = queue[0], q = PYTANIA[qi];
  document.getElementById('tresc-pyt').innerHTML      = q.pytanie;
  document.getElementById('feedback').style.display   = 'none';
  document.getElementById('wraca-info').style.display = 'none';
  document.getElementById('btn-dalej').disabled       = true;
  document.getElementById('lbl-meta').innerHTML       =
    '<span>' + q.zrodlo + '</span><br><span style="color:#4a5568;font-weight:600">pyt. ' + q.numer + '</span>';
  aktualizujPasek();
  var odp = q.odpowiedzi.slice().sort(function() { return Math.random() - 0.5; });
  var lista = document.getElementById('odp-lista');
  lista.innerHTML = '';
  odp.forEach(function(o, i) {
    var btn = document.createElement('button');
    btn.className = 'btn-odp';
    btn.innerHTML = '<span class="litera">' + String.fromCharCode(65+i) + '</span><span>' + o.tekst + '</span>';
    btn.onclick = (function(oi, op, oodp) {
      return function() { wybierzOdp(qi, oi, op, oodp); };
    })(i, o.poprawna, odp);
    lista.appendChild(btn);
  });
  currentOdp = null;
}

function wybierzOdp(qi, wybranyIdx, czyPoprawna, odp) {
  document.querySelectorAll('.btn-odp').forEach(function(b, i) {
    b.disabled = true;
    if (odp[i].poprawna) b.classList.add('poprawna');
    else if (i === wybranyIdx) b.classList.add('zla');
  });
  var fb = document.getElementById('feedback');
  var wi = document.getElementById('wraca-info');
  if (czyPoprawna) {
    fb.textContent = 'Poprawnie!'; fb.className = 'feedback ok'; wi.style.display = 'none';
  } else {
    var dobra = odp.find(function(o) { return o.poprawna; });
    fb.textContent = 'Niepoprawnie. Prawidlowa: ' + dobra.tekst;
    fb.className = 'feedback nok';
    wi.textContent = 'Pytanie wroci ' + X + ' razy pozniej do kolejki.';
    wi.style.display = '';
  }
  fb.style.display = '';
  currentOdp = { poprawna: czyPoprawna, qi: qi };
  document.getElementById('btn-dalej').disabled = false;
}

function nastepne() {
  if (!currentOdp) return;
  var poprawna = currentOdp.poprawna, qi = currentOdp.qi;
  queue.shift();
  if (poprawna) {
    gotPerQ[qi]++;
    if (gotPerQ[qi] >= needPerQ[qi]) mastered.add(qi);
  } else {
    needPerQ[qi] += X;
    for (var k = 0; k < X; k++) {
      var minPos = Math.min(4, queue.length);
      var pos = minPos + Math.floor(Math.random() * Math.max(1, queue.length - minPos + 1));
      queue.splice(pos, 0, qi);
    }
  }
  if (queue.length === 0) pokazKoniec(); else pokazPytanie();
}

function aktualizujPasek() {
  var proc = totalQuestions > 0 ? Math.round((mastered.size / totalQuestions) * 100) : 0;
  document.getElementById('pasek').style.width         = proc + '%';
  document.getElementById('lbl-opanowane').textContent = 'Opanowane: ' + mastered.size + ' / ' + totalQuestions;
  document.getElementById('lbl-kolejka').textContent   = 'W kolejce: ' + queue.length;
}

function pokazKoniec() {
  document.getElementById('ekran-quiz').style.display   = 'none';
  document.getElementById('ekran-koniec').style.display = '';
  document.getElementById('kon-liczba').textContent     = totalQuestions;
  document.getElementById('kon-opis').textContent       =
    'Opanowales wszystkie ' + totalQuestions + ' pytan! Sesja zakonczona.';
}

function restartStart() {
  document.getElementById('ekran-koniec').style.display = 'none';
  document.getElementById('ekran-start').style.display  = '';
}

/* ========== MODAL DUPLIKATOW ========== */
var _dupRows = [];

function budujTabeleDuplikatow() {
  var tbody = document.getElementById('dup-tbody');
  _dupRows = [];
  DUPLIKATY.forEach(function(d, i) {
    var tr = document.createElement('tr');
    var badgeClass = d.wystapienia.length >= 5 ? 'c3' : (d.wystapienia.length >= 3 ? 'c2' : '');
    var sesjeHtml = d.wystapienia.map(function(w) {
      return '<span class="badge-sesja">' + w.sesja + ' <b>&#35;' + w.numer + '</b></span>';
    }).join('');
    tr.innerHTML =
      '<td>' + (i+1) + '</td>' +
      '<td>' + d.pytanie + '</td>' +
      '<td style="text-align:center"><span class="badge-count ' + badgeClass + '">' + d.wystapienia.length + '</span></td>' +
      '<td>' + sesjeHtml + '</td>';
    tr.dataset.text = d.pytanie.toLowerCase();
    tbody.appendChild(tr);
    _dupRows.push(tr);
  });
  aktualizujStatsDup();
}

function filtrujDuplikaty() {
  var q = document.getElementById('dup-search').value.toLowerCase().trim();
  var widoczne = 0;
  _dupRows.forEach(function(tr) {
    var ukryj = q && tr.dataset.text.indexOf(q) === -1;
    tr.classList.toggle('hidden', ukryj);
    if (!ukryj) widoczne++;
  });
  aktualizujStatsDup(widoczne);
}

function aktualizujStatsDup(widoczne) {
  var total = DUPLIKATY.length;
  var txt = 'Lacznie ' + total + ' pytan wystepuje w wiecej niz 1 sesji';
  if (widoczne !== undefined && widoczne !== total) txt += ' (pokazano: ' + widoczne + ')';
  document.getElementById('dup-stats').textContent = txt;
}

function pokazDuplikaty() {
  document.getElementById('dup-search').value = '';
  filtrujDuplikaty();
  document.getElementById('modal-dup').classList.remove('hidden');
  document.body.style.overflow = 'hidden';
}

function zamknijModal() {
  document.getElementById('modal-dup').classList.add('hidden');
  document.body.style.overflow = '';
}

document.addEventListener('keydown', function(e) {
  if (e.key === 'Escape') zamknijModal();
});

/* ========== CSV ========== */
function pobierzCsv() {
  var rows = ['"Lp";"Tresc pytania";"A";"B";"C";"D";"Poprawna";"Sesja";"Nr pyt.";"Wystapienia";"Wszystkie sesje"'];
  PYTANIA.forEach(function(q, i) {
    var abcd = ['','','',''], popr = '';
    q.odpowiedzi.forEach(function(a, j) {
      if (j < 4) { abcd[j] = a.tekst.replace(/"/g,'""'); if (a.poprawna) popr = String.fromCharCode(65+j); }
    });
    // Znajdz wystapienia w DUPLIKATY
    var dupEntry = DUPLIKATY.find(function(d) { return d.pytanie && q.pytanie.indexOf(d.pytanie.substring(0,40)) !== -1; });
    var liczbaSesji = dupEntry ? dupEntry.wystapienia.length : 1;
    var allSesje   = dupEntry ? dupEntry.wystapienia.map(function(w){ return w.sesja+':'+w.numer; }).join(' | ') : q.zrodlo+':'+q.numer;
    var tresc = q.pytanie.replace(/<[^>]+>/g,'').replace(/\s+/g,' ').trim().substring(0,150).replace(/"/g,'""');
    rows.push('"'+(i+1)+'";'+
      '"'+tresc+'";'+
      '"'+abcd[0]+'";'+
      '"'+abcd[1]+'";'+
      '"'+abcd[2]+'";'+
      '"'+abcd[3]+'";'+
      '"'+popr+'";'+
      '"'+q.zrodlo+'";'+
      '"'+q.numer+'";'+
      '"'+liczbaSesji+'";'+
      '"'+allSesje+'"');
  });
  var blob = new Blob(['﻿'+rows.join('\r\n')], {type:'text/csv;charset=utf-8'});
  var a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = 'pytania_r3.csv';
  a.click();
}
</script>
</body>
</html>
'@

$output = $part1 + $jsData + $part2
[System.IO.File]::WriteAllText($outHtml, $output, [System.Text.Encoding]::UTF8)
Write-Host "HTML zapisany: $outHtml"
Write-Host ""
Write-Host "Gotowe! Wygenerowane pliki:"
Write-Host "  testownik.html  - apka z modalom duplikatow i numerami pytan"
Write-Host "  pytania.csv     - pelna baza do Excela ($totalUnique pytan, $totalDups z duplikatami)"
