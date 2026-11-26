<#
.SYNOPSIS
  Dump a .docx body as plain text, with tracked-change and comment markers (default) or as the
  "accept all" / "reject all" plain text (for diffing two redlines, or a redline against its base).

  -Mode marked (default)
    {+AUTHOR+ inserted text}   {-AUTHOR- deleted text}   (nested: {+A+ {-B- text}} = B deleted A's insertion)
    [cN> ... <cN]  comment range    [cN]  comment reference    {+P+} / {-P-}  paragraph mark inserted/deleted
    Paragraph lines are prefixed Pnnn| (nnn = running paragraph index, table cells included).
  -Mode accept   text as if every tracked change were accepted; no markers, no P-index, empty paragraphs dropped.
  -Mode reject   text as if every tracked change were rejected (= the base the other side started from).
  Tables: "TABLE>>" ... "<<TABLE"; cells joined by ' || ', paragraphs inside a cell by ' // '.

  Base check: if the counterparty's reject-all text equals the accept-all text of the file you sent them,
  they worked on that file and made no untracked edits. Rejected insertions leave no trace in the redline,
  so compare accept-all texts to catch them.

.EXAMPLE
  tools\docx-redline-text.ps1 -Docx "C:\path\contract.docx" -Out body.txt
  tools\docx-redline-text.ps1 -Docx "C:\path\contract.docx" -Comments      # append comments.xml dump
  tools\docx-redline-text.ps1 -Docx theirs.docx -Mode reject -Out theirs.rej.txt
  tools\docx-redline-text.ps1 -Docx ours.docx   -Mode accept -Out ours.acc.txt ; diff ours.acc.txt theirs.rej.txt

.NOTES
  No python/pandoc needed: System.IO.Compression + XmlDocument only.
  Read the docx from a copy if Word has it open (OneDrive paths are fine).
#>
param(
  [Parameter(Mandatory=$true)][string]$Docx,
  [string]$Out,
  [switch]$Comments,
  [ValidateSet('marked','accept','reject')][string]$Mode = 'marked'
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
$Marked = ($Mode -eq 'marked')

function Load-Part([System.IO.Compression.ZipArchive]$zip, [string]$name) {
  $e = $zip.GetEntry($name); if (-not $e) { return $null }
  $xd = New-Object System.Xml.XmlDocument; $xd.PreserveWhitespace = $true
  $s = $e.Open(); try { $xd.Load($s) } finally { $s.Close() }
  $xd
}
function NodeText($n) {
  $s = ''
  foreach ($c in $n.ChildNodes) {
    switch ($c.LocalName) {
      't'                 { $s += $c.InnerText }
      'delText'           { if ($Mode -ne 'accept') { $s += $c.InnerText } }
      'tab'               { $s += "`t" }
      'br'                { if ($Marked) { $s += "`n" } else { $s += ' / ' } }
      'commentReference'  { if ($Marked) { $s += '[c' + $c.GetAttribute('id', $W) + ']' } }
      'commentRangeStart' { if ($Marked) { $s += '[c' + $c.GetAttribute('id', $W) + '>' } }
      'commentRangeEnd'   { if ($Marked) { $s += '<c' + $c.GetAttribute('id', $W) + ']' } }
      'ins'               { switch ($Mode) { 'marked' { $s += '{+' + $c.GetAttribute('author', $W) + '+ ' + (NodeText $c) + '}' } 'accept' { $s += (NodeText $c) } 'reject' { } } }
      'del'               { switch ($Mode) { 'marked' { $s += '{-' + $c.GetAttribute('author', $W) + '- ' + (NodeText $c) + '}' } 'accept' { } 'reject' { $s += (NodeText $c) } } }
      'moveTo'            { switch ($Mode) { 'marked' { $s += '{>' + $c.GetAttribute('author', $W) + '> ' + (NodeText $c) + '}' } 'accept' { $s += (NodeText $c) } 'reject' { } } }
      'moveFrom'          { switch ($Mode) { 'marked' { $s += '{<' + $c.GetAttribute('author', $W) + '< ' + (NodeText $c) + '}' } 'accept' { } 'reject' { $s += (NodeText $c) } } }
      'r'                 { $s += (NodeText $c) }
      'hyperlink'         { $s += (NodeText $c) }
      'smartTag'          { $s += (NodeText $c) }
      'sdt'               { $s += (NodeText $c) }
      'sdtContent'        { $s += (NodeText $c) }
      'fldSimple'         { $s += (NodeText $c) }
      default             { }
    }
  }
  $s
}
function ParaText($p) {
  $s = NodeText $p
  if (-not $Marked) { return $s.Trim() }
  $pr = $null
  foreach ($c in $p.ChildNodes) { if ($c.LocalName -eq 'pPr') { foreach ($d in $c.ChildNodes) { if ($d.LocalName -eq 'rPr') { $pr = $d } } } }
  if ($pr) {
    foreach ($d in $pr.ChildNodes) {
      if ($d.LocalName -eq 'ins') { $s += ' {+P+}' }
      if ($d.LocalName -eq 'del') { $s += ' {-P-}' }
    }
  }
  $s
}
$lines = New-Object System.Collections.Generic.List[string]
$script:i = 0
function Walk($container, [string]$indent) {
  foreach ($blk in $container.ChildNodes) {
    switch ($blk.LocalName) {
      'p'   {
        $script:i++
        $t = ParaText $blk
        if ($Marked) { $lines.Add(('{0}P{1:d3}| {2}' -f $indent, $script:i, $t)) }
        elseif ($t -ne '') { $lines.Add($indent + $t) }
      }
      'tbl' {
        $lines.Add($indent + 'TABLE>>')
        $ri = 0
        foreach ($tr in $blk.ChildNodes) {
          if ($tr.LocalName -ne 'tr') { continue }
          $ri++
          $cells = @()
          foreach ($tc in $tr.ChildNodes) {
            if ($tc.LocalName -ne 'tc') { continue }
            $ct = @()
            foreach ($cp in $tc.ChildNodes) {
              if ($cp.LocalName -eq 'p') { $script:i++; $t = ParaText $cp; if ($Marked -or $t -ne '') { $ct += $t } }
              elseif ($cp.LocalName -eq 'tbl') { $ct += '[nested table]' }
            }
            $cells += ($ct -join ' // ')
          }
          if ($Marked) { $lines.Add(('{0}  R{1}| {2}' -f $indent, $ri, ($cells -join ' || '))) }
          else { $lines.Add($indent + '  | ' + ($cells -join ' || ')) }
        }
        $lines.Add($indent + '<<TABLE')
      }
      'sdt' { foreach ($c in $blk.ChildNodes) { if ($c.LocalName -eq 'sdtContent') { Walk $c $indent } } }
      default { }
    }
  }
}

$zip = [System.IO.Compression.ZipFile]::OpenRead($Docx)
try {
  $doc = Load-Part $zip 'word/document.xml'
  if (-not $doc) { throw "word/document.xml not found in $Docx" }
  $body = $null
  foreach ($c in $doc.DocumentElement.ChildNodes) { if ($c.LocalName -eq 'body') { $body = $c } }
  Walk $body ''
  if ($Comments) {
    $cm = Load-Part $zip 'word/comments.xml'
    $lines.Add('')
    $lines.Add('=== COMMENTS ===')
    if ($cm) {
      foreach ($c in $cm.DocumentElement.ChildNodes) {
        if ($c.LocalName -ne 'comment') { continue }
        $paras = @(); foreach ($p in $c.ChildNodes) { if ($p.LocalName -eq 'p') { $paras += (ParaText $p) } }
        $lines.Add(('[c{0}] {1} ({2}): {3}' -f $c.GetAttribute('id', $W), $c.GetAttribute('author', $W), $c.GetAttribute('date', $W), ($paras -join ' / ')))
      }
    } else { $lines.Add('(no comments.xml)') }
  }
} finally { $zip.Dispose() }

if ($Out) {
  [IO.File]::WriteAllLines($Out, $lines, (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ("{0} lines -> {1}" -f $lines.Count, $Out)
} else {
  $lines
}
