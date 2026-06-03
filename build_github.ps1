# build_github.ps1
# Generuje gotowy folder /docs/ do wrzucenia na GitHub Pages

$srcFolder  = "C:\Users\A270704\Desktop\Checker\Testownik"
$outFolder  = "C:\Users\A270704\Desktop\Checker\github_pages"
$imgFolder  = "$outFolder\images"
$outHtml    = "$outFolder\index.html"

# Przygotuj katalogi
if (Test-Path $outFolder) { Remove-Item $outFolder -Recurse -Force }
New-Item -ItemType Directory -Path $outFolder | Out-Null
New-Item -ItemType Directory -Path $imgFolder | Out-Null
Write-Host "Folder wyjsciowy: $outFolder"

$srcFiles = Get-ChildItem $srcFolder -Filter "*.html" |
    Where-Object { $_.Name -match "kwalifikacje" -and $_.Name -notlike "testownik*" } |
    Sort-Object Name

Write-Host "Znaleziono $($srcFiles.Count) plikow zrodlowych"

function Strip-Html($text) {
    $text -replace '<[^>]+>', '' -replace '\s+', ' ' -replace '&nbsp;', ' ' -replace '&amp;', '&' |
        ForEach-Object { $_.Trim().ToLower() }
}

# Zamien nazwe folderu na krotki prefiks, np. "r3_czerwiec_2020"
function Get-Prefix($fileName) {
    $fileName -replace ' - kwalifikacje w zawodzie\.html', '' -replace ' ', '_' -replace '-', '_'
}

$allQuestions = [System.Collections.Generic.List[object]]::new()
$seenKeys     = [System.Collections.Generic.HashSet[string]]::new()
$copiedImgs   = @{}  # stara sciezka -> nowa nazwa pliku w images/

foreach ($file in $srcFiles) {
    $html    = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
    $prefix  = Get-Prefix $file.Name
    $filesDir = "$srcFolder\" + ([System.IO.Path]::GetFileNameWithoutExtension($file.Name)) + "_files"

    $chunks = $html -split '(?=<li class="wpProQuiz_listItem")'
    $chunks = $chunks | Where-Object { $_ -match 'wpProQuiz_listItem' }

    foreach ($chunk in $chunks) {
        $numM  = [regex]::Match($chunk, 'Pytanie <span>(\d+)</span>')
        $num   = if ($numM.Success) { [int]$numM.Groups[1].Value } else { 0 }

        $txtM  = [regex]::Match($chunk, '(?s)<div class="wpProQuiz_question_text">(.*?)</div>')
        $qText = if ($txtM.Success) { $txtM.Groups[1].Value.Trim() } else { "" }

        $plain = Strip-Html $qText
        $key   = $plain.Substring(0, [Math]::Min(120, $plain.Length))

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
        if (-not $seenKeys.Add($key)) { continue }

        # Znajdz obrazki i skopiuj je do images/ z unikalnym prefiksem
        $imgMatches = [regex]::Matches($qText, 'src="([^"]+)"')
        foreach ($im in $imgMatches) {
            $origSrc  = $im.Groups[1].Value   # np. ./r3_styczen_2026 - kwalifikacje w zawodzie_files/r3_rysunek2.png
            $imgName  = [System.IO.Path]::GetFileName($origSrc)
            $srcPath  = "$filesDir\$imgName"

            if (-not $copiedImgs.ContainsKey($origSrc)) {
                $newName  = $prefix + "_" + $imgName   # np. r3_styczen_2026_r3_rysunek2.png
                $destPath = "$imgFolder\$newName"
                if (Test-Path $srcPath) {
                    Copy-Item $srcPath $destPath
                    $copiedImgs[$origSrc] = $newName
                } else {
                    Write-Host "  BRAK: $srcPath"
                }
            }
        }

        # Zaktualizuj sciezki w tekscie pytania
        foreach ($origSrc in $copiedImgs.Keys) {
            $newName = $copiedImgs[$origSrc]
            $qText   = $qText -replace [regex]::Escape($origSrc), "images/$newName"
        }

        $srcName = $file.Name -replace ' - kwalifikacje w zawodzie\.html', ''
        $allQuestions.Add([PSCustomObject]@{
            num     = $num
            source  = $srcName
            qText   = $qText
            answers = $answers
        })
    }
}

Write-Host "Unikalne pytania: $($allQuestions.Count)"
Write-Host "Skopiowanych obrazkow: $($copiedImgs.Count)"

# Buduj tablice JS
$jsLines = [System.Collections.Generic.List[string]]::new()
$jsLines.Add("const PYTANIA = [")
foreach ($q in $allQuestions) {
    $qEsc   = $q.qText -replace '\\', '\\' -replace '"', '\"' -replace "`r`n", '\n' -replace "`n", '\n' -replace "`r", '\n'
    $srcEsc = $q.source -replace '"', '\"'
    $jsLines.Add("  {")
    $jsLines.Add("    zrodlo: `"$srcEsc`",")
    $jsLines.Add("    pytanie: `"$qEsc`",")
    $jsLines.Add("    odpowiedzi: [")
    $labels = @('A','B','C','D')
    $i = 0
    foreach ($a in $q.answers) {
        $aEsc    = $a.text -replace '\\', '\\' -replace '"', '\"'
        $correct = if ($a.correct) { "true" } else { "false" }
        $jsLines.Add("      { litera: `"$($labels[$i])`", tekst: `"$aEsc`", poprawna: $correct },")
        $i++
        if ($i -ge 4) { break }
    }
    $jsLines.Add("    ]")
    $jsLines.Add("  },")
}
$jsLines.Add("];")
$jsData = $jsLines -join "`n"

# HTML (identyczny jak w build_testownik.ps1)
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
#ekran-start, #ekran-quiz, #ekran-koniec { max-width: 840px; margin: 0 auto; padding: 20px; }
#ekran-start  { text-align: center; padding-top: 60px; }
#ekran-koniec { text-align: center; padding-top: 60px; }
#ekran-start h1 { font-size: 2rem; color: #1a365d; margin-bottom: 8px; }
#ekran-start p  { color: #4a5568; margin-bottom: 28px; font-size: 1rem; }
.start-form { background: #fff; border-radius: 12px; padding: 28px; box-shadow: 0 2px 12px rgba(0,0,0,.08);
  display: inline-block; text-align: left; min-width: 340px; margin-bottom: 20px; }
.start-form label { display: block; font-size: .9rem; color: #4a5568; margin-bottom: 4px; margin-top: 14px; }
.start-form label:first-child { margin-top: 0; }
.start-form input[type=number] { width: 100%; padding: 8px 12px; border: 2px solid #e2e8f0;
  border-radius: 6px; font-size: 1rem; color: #2d3748; }
.start-form input[type=number]:focus { outline: none; border-color: #2b6cb0; }
.info-box { background: #ebf4ff; border-left: 3px solid #2b6cb0; border-radius: 6px;
  padding: 10px 14px; font-size: .85rem; color: #2c5282; margin-top: 14px; line-height: 1.5; }
.btn-start { background: #2b6cb0; color: #fff; border: none; padding: 13px 44px;
  font-size: 1.05rem; border-radius: 8px; cursor: pointer; margin-top: 6px; }
.btn-start:hover { background: #2c5282; }
.top-bar { background: #fff; border-radius: 10px; padding: 12px 16px;
  box-shadow: 0 1px 6px rgba(0,0,0,.07); margin-bottom: 14px;
  display: flex; align-items: center; gap: 16px; flex-wrap: wrap; }
.pasek-wrap { flex: 1; min-width: 120px; }
.pasek-bg   { background: #e2e8f0; border-radius: 999px; height: 8px; }
.pasek-fill { background: #38a169; height: 8px; border-radius: 999px; transition: width .4s; }
.lbl-opanowane { font-size: .82rem; color: #718096; margin-top: 3px; }
.lbl-kolejka   { font-size: .82rem; color: #718096; white-space: nowrap; }
.lbl-zrodlo    { font-size: .78rem; color: #a0aec0; white-space: nowrap; }
.karta { background: #fff; border-radius: 12px; padding: 26px;
  box-shadow: 0 2px 12px rgba(0,0,0,.08); margin-bottom: 16px; }
.tresc-pytania { font-size: 1.05rem; color: #1a202c; line-height: 1.65; }
.tresc-pytania img { max-width: 100%; height: auto; margin-top: 12px; border-radius: 6px; display: block; }
.tresc-pytania p { margin-bottom: 6px; }
.odpowiedzi { display: flex; flex-direction: column; gap: 9px; margin-top: 18px; }
.btn-odp { display: flex; align-items: center; gap: 12px;
  background: #f7fafc; border: 2px solid #e2e8f0; border-radius: 8px;
  padding: 11px 15px; cursor: pointer; font-size: 1rem; color: #2d3748; text-align: left;
  transition: border-color .15s, background .15s; width: 100%; }
.btn-odp:hover:not(:disabled) { border-color: #2b6cb0; background: #ebf4ff; }
.litera { min-width: 30px; height: 30px; border-radius: 50%; background: #e2e8f0;
  display: flex; align-items: center; justify-content: center;
  font-weight: 700; font-size: .85rem; color: #4a5568; flex-shrink: 0; }
.btn-odp.poprawna { border-color: #38a169; background: #f0fff4; }
.btn-odp.poprawna .litera { background: #38a169; color: #fff; }
.btn-odp.zla      { border-color: #e53e3e; background: #fff5f5; }
.btn-odp.zla .litera { background: #e53e3e; color: #fff; }
.btn-odp:disabled { cursor: default; }
.feedback { margin-top: 13px; font-weight: 600; font-size: .98rem;
  padding: 10px 14px; border-radius: 6px; }
.feedback.ok  { background: #f0fff4; color: #276749; }
.feedback.nok { background: #fff5f5; color: #9b2c2c; }
.wraca-info   { font-size: .82rem; color: #9b2c2c; margin-top: 4px; }
.nav { display: flex; justify-content: flex-end; margin-top: 6px; }
.btn-dalej { background: #2b6cb0; color: #fff; border: none; padding: 10px 28px;
  border-radius: 8px; font-size: 1rem; cursor: pointer; }
.btn-dalej:hover  { background: #2c5282; }
.btn-dalej:disabled { background: #a0aec0; cursor: default; }
.kolko { width: 150px; height: 150px; border-radius: 50%; border: 8px solid #38a169;
  display: inline-flex; flex-direction: column; align-items: center; justify-content: center; margin-bottom: 20px; }
.kolko-liczba { font-size: 2.4rem; font-weight: 700; color: #38a169; }
.kolko-sub    { font-size: .9rem; color: #718096; }
#ekran-koniec h2 { color: #276749; margin-bottom: 10px; }
#ekran-koniec p  { color: #4a5568; margin-bottom: 24px; }
.btn-restart { background: #2b6cb0; color: #fff; border: none; padding: 12px 32px;
  font-size: 1rem; border-radius: 8px; cursor: pointer; }
.btn-restart:hover { background: #2c5282; }
</style>
</head>
<body>
<div id="ekran-start">
  <h1>Testownik R3</h1>
  <p id="stat-pytania">Ladowanie...</p>
  <div class="start-form">
    <label for="inp-n">Ile razy kazde pytanie ma sie pojawic na start?</label>
    <input type="number" id="inp-n" value="2" min="1" max="20">
    <label for="inp-x">O ile powtorzen zwiekszyc pytanie po blednej odpowiedzi?</label>
    <input type="number" id="inp-x" value="2" min="1" max="10">
    <div class="info-box">
      Pytania z bledna odpowiedzia wracaja pozniej do kolejki.<br>
      Sesja konczy sie gdy poprawnie odpiszesz na wszystkie pytania wymagana liczbe razy.
    </div>
  </div>
  <br>
  <button class="btn-start" onclick="startQuiz()">Rozpocznij sesje</button>
</div>
<div id="ekran-quiz" style="display:none">
  <div class="top-bar">
    <div class="pasek-wrap">
      <div class="pasek-bg"><div class="pasek-fill" id="pasek" style="width:0%"></div></div>
      <div class="lbl-opanowane" id="lbl-opanowane">Opanowane: 0 / 0</div>
    </div>
    <div class="lbl-kolejka" id="lbl-kolejka">Kolejka: 0</div>
    <div class="lbl-zrodlo" id="lbl-zrodlo"></div>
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
<div id="ekran-koniec" style="display:none">
  <div class="kolko">
    <span class="kolko-liczba" id="kon-liczba">0</span>
    <span class="kolko-sub">pytan</span>
  </div>
  <h2>Brawo! Sesja zakonczona!</h2>
  <p id="kon-opis"></p>
  <button class="btn-restart" onclick="restartStart()">Nowa sesja</button>
</div>
<script>
'@

$part2 = @'
let N = 2, X = 2;
let queue = [];
let mastered = new Set();
let needPerQ = {}, gotPerQ = {};
let currentOdp = null;
let totalQuestions = 0;

window.onload = function() {
  totalQuestions = PYTANIA.length;
  document.getElementById('stat-pytania').textContent =
    'Baza: ' + totalQuestions + ' unikalnych pytan z 12 sesji egzaminacyjnych';
};

function shuffle(arr) {
  for (let i = arr.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [arr[i], arr[j]] = [arr[j], arr[i]];
  }
  return arr;
}

function startQuiz() {
  N = Math.max(1, parseInt(document.getElementById('inp-n').value) || 2);
  X = Math.max(1, parseInt(document.getElementById('inp-x').value) || 2);
  queue = []; mastered = new Set(); needPerQ = {}; gotPerQ = {};
  PYTANIA.forEach(function(_, i) {
    needPerQ[i] = N; gotPerQ[i] = 0;
    for (let r = 0; r < N; r++) queue.push(i);
  });
  shuffle(queue);
  document.getElementById('ekran-start').style.display = 'none';
  document.getElementById('ekran-quiz').style.display  = '';
  pokazPytanie();
}

function pokazPytanie() {
  if (queue.length === 0) { pokazKoniec(); return; }
  const qi = queue[0], q = PYTANIA[qi];
  document.getElementById('tresc-pyt').innerHTML      = q.pytanie;
  document.getElementById('feedback').style.display   = 'none';
  document.getElementById('wraca-info').style.display = 'none';
  document.getElementById('btn-dalej').disabled       = true;
  document.getElementById('lbl-zrodlo').textContent   = q.zrodlo;
  aktualizujPasek();
  const odp = [...q.odpowiedzi].sort(() => Math.random() - 0.5);
  const lista = document.getElementById('odp-lista');
  lista.innerHTML = '';
  odp.forEach(function(o, i) {
    const btn = document.createElement('button');
    btn.className = 'btn-odp';
    btn.innerHTML = '<span class="litera">' + String.fromCharCode(65+i) + '</span><span>' + o.tekst + '</span>';
    btn.onclick = function() { wybierzOdp(qi, i, o.poprawna, odp); };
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
  const fb = document.getElementById('feedback');
  const wi = document.getElementById('wraca-info');
  if (czyPoprawna) {
    fb.textContent = 'Poprawnie!';
    fb.className = 'feedback ok';
    wi.style.display = 'none';
  } else {
    const dobra = odp.find(function(o) { return o.poprawna; });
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
  const { poprawna, qi } = currentOdp;
  queue.shift();
  if (poprawna) {
    gotPerQ[qi]++;
    if (gotPerQ[qi] >= needPerQ[qi]) mastered.add(qi);
  } else {
    needPerQ[qi] += X;
    for (let k = 0; k < X; k++) {
      const minPos = Math.min(4, queue.length);
      const pos = minPos + Math.floor(Math.random() * Math.max(1, queue.length - minPos + 1));
      queue.splice(pos, 0, qi);
    }
  }
  if (queue.length === 0) pokazKoniec();
  else pokazPytanie();
}

function aktualizujPasek() {
  const proc = totalQuestions > 0 ? Math.round((mastered.size / totalQuestions) * 100) : 0;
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
</script>
</body>
</html>
'@

$output = $part1 + $jsData + $part2
[System.IO.File]::WriteAllText($outHtml, $output, [System.Text.Encoding]::UTF8)
Write-Host "Gotowe!"
Write-Host ""
Write-Host "Zawartosc folderu do wrzucenia na GitHub:"
Get-ChildItem $outFolder -Recurse | Select-Object FullName, Length |
    ForEach-Object { Write-Host "  $($_.FullName.Replace($outFolder,''))" }
