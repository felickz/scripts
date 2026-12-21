# Run with pwsh -File pwsh/GitHub/tests/PatternHistory.Tests.ps1
# Offline tests. Use fixture data and never invoke a real gh command.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
. "$root/PatternHistory.ps1"
function Assert-True($ok, $message) { if (!$ok) { throw $message } }
$mock = @{}
function gh {
    $mock.call = $args -join ' '
    $mock.payload = ($input | ConvertFrom-Json).body
    $global:LASTEXITCODE = $mock.code
}
function Invoke-RestMethod {
    param($Uri)
    if ($Uri -notlike "https://api.github.com/gists/*/comments?*") { throw "Unexpected request $Uri" }
    ,@([pscustomobject]@{id=42;user=@{login='felickz'};body="# GitHub`n<!-- inventory:$mock.previousId -->";created_at='2026-05-07T17:45:36Z'})
}
$old = [ordered]@{
    GitHub = [ordered]@{'Demo / token'='Push protection: False'}
    ADO = [ordered]@{old='A'}
    NonProvider = [ordered]@{same='B'}
}
$new = [ordered]@{
    GitHub = [ordered]@{'Demo / token'='Push protection: True'}
    ADO = [ordered]@{new='A'}
    NonProvider = [ordered]@{same='B'}
}
$mock.previousId = Get-InventoryId $old
Assert-True ($mock.previousId -ne (Get-InventoryId $new)) 'Same-count changes must invalidate the snapshot.'
$delta = (Get-PatternChanges $old $new) -join "`n"
foreach ($part in 'Patterns Added','Patterns Removed','False → True','No changes detected') {
    Assert-True ($delta.Contains($part)) "Missing $part"
}

$dir = New-Item -Type Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
$exitBefore = $global:LASTEXITCODE
$token = $env:GH_TOKEN
$staged = $env:GH_AW_SAFE_OUTPUTS_STAGED
try {
    $env:GH_TOKEN = 'mock-only'
    $env:GH_AW_SAFE_OUTPUTS_STAGED = 'false'
    $mock.code = 0
    $update = "$root/Update-PatternHistory.ps1"
    & $update -Directory $dir.FullName -Publish
    Assert-True (!$mock.call) 'No pending report should skip posting.'
    $pending = Join-Path $dir.FullName 'pending.json'
    @{previous=42;body='test inventory'} | ConvertTo-Json | Set-Content $pending
    & $update -Directory $dir.FullName -Publish
    Assert-True ($mock.call -eq "api --method POST gists/$PatternGist/comments --input - --silent") 'Expected append only.'
    Assert-True ($mock.payload -eq 'test inventory') 'Incorrect payload.'
    $mock.code = 1
    try { & $update -Directory $dir.FullName -Publish; throw 'Expected failure' }
    catch { if ($_.Exception.Message -notlike 'Gist append failed*') { throw } }
    @{previous=41;body='stale'} | ConvertTo-Json | Set-Content $pending
    try { & $update -Directory $dir.FullName -Publish; throw 'Expected stale state refusal' }
    catch { if ($_.Exception.Message -notlike 'History changed*') { throw } }
    'Pattern history tests passed.'
} finally {
    $global:LASTEXITCODE = $exitBefore
    $env:GH_TOKEN = $token
    $env:GH_AW_SAFE_OUTPUTS_STAGED = $staged
    Remove-Item -LiteralPath (Join-Path $dir.FullName 'pending.json') -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $dir.FullName
}
