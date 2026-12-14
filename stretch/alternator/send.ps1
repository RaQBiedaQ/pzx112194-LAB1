# ai-generated: 80% - Claude wrote this PowerShell equivalent of the course's send.sh (no bash or jq on my Windows machine); I run it and read the answers
# Sends every line of requests.jsonl to Alternator with curl.exe, in order; line i of the output is the answer to request i.
#   Get-Content stretch\alternator\requests.jsonl | .\stretch\alternator\send.ps1 | Set-Content -Encoding ascii stretch\alternator\responses.jsonl
param([string]$Url = "http://127.0.0.1:8000/")
$tmp = [System.IO.Path]::GetTempFileName()
foreach ($line in $input) {
  if ([string]::IsNullOrWhiteSpace($line)) { continue }
  $target = ($line | ConvertFrom-Json).target
  $i = $line.IndexOf('"body":')
  $body = $line.Substring($i + 7).TrimEnd()
  $body = $body.Substring(0, $body.Length - 1)
  [System.IO.File]::WriteAllText($tmp, $body)
  curl.exe -sS $Url -H "X-Amz-Target: $target" -H "Content-Type: application/x-amz-json-1.0" --data-binary "@$tmp"
}
Remove-Item $tmp
