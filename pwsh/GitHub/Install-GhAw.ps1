# PowerShell 7 on Windows. Run as your normal user.
param([ValidatePattern('^v[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9.-]+)?$')][string]$Tag)
$ErrorActionPreference='Stop'
$gh=(Get-Command gh.exe -ErrorAction SilentlyContinue).Source
if(!$gh){$gh=Join-Path $env:ProgramFiles 'GitHub CLI\gh.exe'}
if(!(Test-Path $gh)){throw 'Install GitHub CLI first.'}
$root=if($env:XDG_DATA_HOME){Join-Path $env:XDG_DATA_HOME 'gh'}else{Join-Path $env:LOCALAPPDATA 'GitHub CLI'}
$dest=Join-Path $root 'extensions\gh-aw'
$exe=Join-Path $dest 'gh-aw.exe'
if(Test-Path $exe){& $gh aw version; if($LASTEXITCODE){throw 'Existing extension failed verification.'};return}
$arch=switch([Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()){
 'X64' {'amd64'}
 'Arm64' {'arm64'}
 default {throw 'Expected Windows x64 or ARM64.'}
}
$base='https://github.com/github/gh-aw/releases'
if(!$Tag){
 $latest=Invoke-WebRequest "$base/latest" -Method Head
 $url=$latest.BaseResponse.RequestMessage.RequestUri.AbsoluteUri
 if($url -notmatch '^https://github\.com/github/gh-aw/releases/tag/(v\d+\.\d+\.\d+)$'){throw "Unexpected release location $url"}
 $Tag=$Matches[1]
}
$asset="windows-$arch.exe"
Write-Host "Downloading github/gh-aw $Tag $asset"
$ProgressPreference='SilentlyContinue'
$checks=(Invoke-WebRequest "$base/download/$Tag/checksums.txt").Content
if($checks -is [byte[]]){$checks=[Text.Encoding]::UTF8.GetString($checks)}
$lines=@($checks -split '\r?\n' | Where-Object {$_ -cmatch ('\s+\*?'+[regex]::Escape($asset)+'\s*$')})
if($lines.Count -ne 1 -or $lines[0] -notmatch '^([a-fA-F0-9]{64})\s+'){throw 'Missing, malformed or duplicate checksum.'}
$expected=$Matches[1]
New-Item -Path $dest -ItemType Directory -Force | Out-Null
$temp=Join-Path $dest ([guid]::NewGuid().ToString()+'.tmp')
try{
 Invoke-WebRequest "$base/download/$Tag/$asset" -OutFile $temp
 if((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ne $expected){throw 'SHA256 mismatch. Stopping.'}
 Write-Host "Verified SHA256 $expected"
 [IO.File]::Move($temp,$exe)
}finally{
 if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp}
}
Write-Host $exe
& $gh aw version
if($LASTEXITCODE){throw 'gh aw version failed.'}
