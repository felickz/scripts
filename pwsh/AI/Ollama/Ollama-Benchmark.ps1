param([ValidateSet('before','after')][string]$Phase='after')
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Net.Http
if (-not ('NvFans' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class NvFans {
 [StructLayout(LayoutKind.Sequential)] struct Info {public uint version,fan,speed;}
 [DefaultDllImportSearchPaths(DllImportSearchPath.System32)] [DllImport("nvml.dll")] static extern int nvmlInit_v2();
 [DefaultDllImportSearchPaths(DllImportSearchPath.System32)] [DllImport("nvml.dll")] static extern int nvmlDeviceGetHandleByIndex_v2(uint n,out IntPtr h);
 [DefaultDllImportSearchPaths(DllImportSearchPath.System32)] [DllImport("nvml.dll")] static extern int nvmlDeviceGetFanSpeedRPM(IntPtr h, ref Info v);
 static IntPtr h;
 public static int RPM(uint n) {
  try {
   if(h==IntPtr.Zero && (nvmlInit_v2()!=0 || nvmlDeviceGetHandleByIndex_v2(0,out h)!=0)) return -1;
   Info v=new Info{version=0x100000c,fan=n};
   int rc=nvmlDeviceGetFanSpeedRPM(h,ref v);
   return rc==0 ? (int)v.speed : -rc;
  }catch{return -1;}
 }
}
'@
}

$mhz= (@(Get-CimInstance Win32_PhysicalMemory | Select-Object -ExpandProperty ConfiguredClockSpeed -Unique) -join '+')
$base='http://127.0.0.1:11434/api'
if ([Environment]::GetEnvironmentVariable('OLLAMA_NO_CLOUD','User') -ne '1'){throw 'Expected local only Ollama'}
$target='gpt-oss:20b'
$model=(Invoke-RestMethod "$base/tags").models | Where-Object name -eq $target
if(!$model){throw 'Missing local gpt-oss:20b'}
$folder=Join-Path $PSScriptRoot ($Phase+'-'+$mhz+'-'+(Get-Date -Format yyyyMMdd-HHmmss))
New-Item -ItemType Directory $folder | Out-Null
$client=[Net.Http.HttpClient]::new()
$client.Timeout=[timespan]::FromMinutes(5)
function Measure-Card {
 $a= (& "$env:WINDIR\System32\nvidia-smi.exe" -i 0 --query-gpu=power.draw.instant,power.draw.average,temperature.gpu,fan.speed,utilization.gpu,memory.used --format=csv,noheader,nounits) -split ',\s*'
 if($a.Count -ne 6){throw 'GPU data missing'}
 $r=[pscustomobject]@{Time=(Get-Date -Format o);Mode=$mode;Run=$run;Watts=[double]$a[0];Avg1s=[double]$a[1];TempC=[double]$a[2];FanPct=[int]$a[3];RPM0=[NvFans]::RPM(0);RPM1=[NvFans]::RPM(1);GpuPct=[int]$a[4];VRAMMiB=[int]$a[5]}
 $r | Export-Csv "$folder\sensors.csv" -Append
 if($r.TempC -ge 80 -or ($r.TempC -ge 70 -and ($r.RPM0 -le 0 -or $r.RPM1 -le 0))){$client.CancelPendingRequests(); throw 'Cooling check stopped benchmark'}
 $r
}
try {
foreach($mode in 'Auto','Hybrid'){
 $opts=@{num_ctx=4096;temperature=0;seed=42;num_predict=256}
 if($mode -eq 'Hybrid'){$opts.num_gpu=10}
 $runs=0..3
 if($mode -eq 'Auto'){$runs+=4..23}
 foreach($run in $runs){
  if($run -eq 4){$loadTimer=[Diagnostics.Stopwatch]::StartNew()}
  if($run -gt 4 -and $loadTimer.Elapsed.TotalSeconds -ge 60){break}
  $prompt="Case $run. Write Python functions for sorting, searching and merging sorted arrays with detailed unit tests, explanations, and examples. Provide at least 600 words."
  if($run -eq 0){$prompt='In one short sentence explain why we test code.'}
  elseif($run -le 3){$prompt+= " Review this sample input: " + ((1..280) -join ',')}
  else{$prompt+= " Review this sample input: " + ((1..1400) -join ',')}
  $body=@{model=$target;messages=@(@{role='user';content=$prompt});stream=$false;think='low';options=$opts;keep_alive='5m'} | ConvertTo-Json -Depth 6 -Compress
  $data=[Net.Http.StringContent]::new($body,[Text.Encoding]::UTF8,'application/json')
  $request=$client.PostAsync("$base/chat",$data)
  $samples=@(do {Measure-Card;Start-Sleep -Milliseconds 180} until ($request.IsCompleted))
  $resp=$request.GetAwaiter().GetResult()
  $result=$resp.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
  if(!$result.done){throw $result.error}
  $loaded=(Invoke-RestMethod "$base/ps").models | Where-Object name -eq $target
  if(!$loaded){throw 'Model placement unavailable'}
  if($run -le 1){$result.message.content | Set-Content "$folder\$mode-$run.txt"}
  $row=[pscustomobject]@{Mode=$mode;Run=$run;RAM=$mhz;Digest=$model.digest;GPUpercent=[math]::Round(100*$loaded.size_vram/$loaded.size,1);Prompt=$result.prompt_eval_count;PromptTPS=[math]::Round(1e9*$result.prompt_eval_count/$result.prompt_eval_duration,1);Tokens=$result.eval_count;TPS=[math]::Round(1e9*$result.eval_count/$result.eval_duration,2);PeakW=($samples.Watts|Measure-Object -Maximum).Maximum;PeakC=($samples.TempC|Measure-Object -Maximum).Maximum;RPM0=($samples.RPM0|Measure-Object -Maximum).Maximum;RPM1=($samples.RPM1|Measure-Object -Maximum).Maximum}
  $row | Export-Csv "$folder\results.csv" -Append
  if($run -le 4){$row | ConvertTo-Json -Compress}
 }
 Invoke-RestMethod "$base/generate" -Method Post -ContentType application/json -Body '{"model":"gpt-oss:20b","keep_alive":0}' | Out-Null
}
}finally{$client.Dispose()}
"Saved to $folder"
function Show-Medians($path) {
 $rows=Import-Csv (Join-Path $path 'results.csv')
 foreach($kind in 'Auto','Hybrid'){
  $series=@($rows | Where-Object { $_.Mode -eq $kind -and [int]$_.Run -in 1..3 })
  if ($series.Count -ne 3){throw 'Incomplete comparison'}
  [pscustomobject]@{
   Mode=$kind;RAM=$series[0].RAM;GpuShare=$series[0].GPUpercent
   InputTPS=([double[]]$series.PromptTPS | Sort-Object)[1]
   OutputTPS=([double[]]$series.TPS | Sort-Object)[1]
  }
 }
}
$current=Show-Medians $folder
$current | Format-Table
if($Phase -eq 'after'){
 $old=Get-ChildItem $PSScriptRoot -Directory -Filter 'before-*' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
 if($old){
  $baseline=Show-Medians $old.FullName
  $baseline | Format-Table
  foreach($item in $current){
   $prev=$baseline | Where-Object Mode -eq $item.Mode
   if($prev.GpuShare -ne $item.GpuShare){Write-Warning 'GPU placement changed'}
   '{0}: {1:N1}% output speed change, {2:N2}s saved per 1000 output tokens' -f $item.Mode,(100*($item.OutputTPS/$prev.OutputTPS-1)),(1000/$prev.OutputTPS-1000/$item.OutputTPS)
  }
 }
}
