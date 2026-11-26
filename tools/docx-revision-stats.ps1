<#
.SYNOPSIS
  Who changed what, when: tracked-change counts per author/kind and per author/hour, comment counts
  per author/hour, and docProps/core.xml metadata (creator, lastModifiedBy, created, modified).

  Run it first when a redline arrives. It tells which base the sender worked on (which earlier authors'
  changes are still present), whether they accepted everything before editing (only their own author
  remains), and whether comments were added or re-numbered.

.EXAMPLE
  tools\docx-revision-stats.ps1 -Docx "C:\path\contract_redline.docx"

.NOTES
  w:date is whatever the sender's editor wrote: Word writes UTC ("Z"), some editors write local time
  with a "Z" suffix. Compare against core.xml modified before trusting the hour.
  No python/pandoc needed: System.IO.Compression + XmlDocument only.
#>
param([Parameter(Mandatory=$true)][string]$Docx)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
$zip = [System.IO.Compression.ZipFile]::OpenRead($Docx)
try {
  "### $Docx"
  $e = $zip.GetEntry('docProps/core.xml')
  if ($e) {
    $st = $e.Open(); $sr = New-Object IO.StreamReader($st); $core = $sr.ReadToEnd(); $sr.Close()
    $m = [regex]::Matches($core, '<(dc:creator|cp:lastModifiedBy|dcterms:created|dcterms:modified|cp:revision)[^>]*>([^<]*)<')
    foreach ($x in $m) { "  core: {0} = {1}" -f $x.Groups[1].Value, $x.Groups[2].Value }
  }
  $e = $zip.GetEntry('word/document.xml'); $xd = New-Object System.Xml.XmlDocument; $xd.PreserveWhitespace = $true
  $st = $e.Open(); try { $xd.Load($st) } finally { $st.Close() }
  $ns = New-Object System.Xml.XmlNamespaceManager($xd.NameTable); $ns.AddNamespace('w', $W)
  $rows = @()
  foreach ($kind in 'ins','del','moveTo','moveFrom') {
    foreach ($n in $xd.SelectNodes("//w:$kind", $ns)) {
      $d = $n.GetAttribute('date', $W); if ($d.Length -ge 16) { $d = $d.Substring(0, 16) }
      $rows += [pscustomobject]@{ kind = $kind; author = $n.GetAttribute('author', $W); date = $d }
    }
  }
  "  -- tracked changes: {0} --" -f $rows.Count
  $rows | Group-Object author, kind | Sort-Object Name | ForEach-Object { "  {0,-28} {1,4}" -f $_.Name, $_.Count }
  "  -- tracked changes by author / date-hour --"
  $rows | Group-Object author, date | Sort-Object Name | ForEach-Object { "  {0,-40} {1,4}" -f $_.Name, $_.Count }
  $e = $zip.GetEntry('word/comments.xml')
  if ($e) {
    $cd = New-Object System.Xml.XmlDocument; $st = $e.Open(); try { $cd.Load($st) } finally { $st.Close() }
    $cs = @()
    foreach ($c in $cd.DocumentElement.ChildNodes) {
      if ($c.LocalName -ne 'comment') { continue }
      $d = $c.GetAttribute('date', $W); if ($d.Length -ge 16) { $d = $d.Substring(0, 16) }
      $cs += [pscustomobject]@{ author = $c.GetAttribute('author', $W); date = $d; id = $c.GetAttribute('id', $W) }
    }
    "  -- comments: {0} --" -f $cs.Count
    $cs | Group-Object author | ForEach-Object { "  {0,-28} {1,4}" -f $_.Name, $_.Count }
    $cs | Group-Object author, date | Sort-Object Name | ForEach-Object { "  {0,-40} {1,4}" -f $_.Name, $_.Count }
  } else { "  -- comments: none --" }
} finally { $zip.Dispose() }
