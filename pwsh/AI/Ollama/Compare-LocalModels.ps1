# PowerShell 7. Run with no other models loaded. Re-run after BIOS change.
param([string[]]$Models=@('gpt-oss:20b','gemma4:26b','gemma4:31b'))
$ErrorActionPreference='Stop'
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
$client=[Net.Http.HttpClient]::new()
$client.Timeout=[timespan]::FromMinutes(5)
$base='http://127.0.0.1:11434/api'
$clock=(Get-CimInstance Win32_PhysicalMemory | Select-Object -ExpandProperty ConfiguredClockSpeed -Unique) -join '+'
$log="$env:LOCALAPPDATA\Ollama\server.log"
$out=Join-Path $PSScriptRoot ("Model-Comparison-"+$clock+".csv")
function Send-Local($endpoint,$payload) {
 $body=$payload|ConvertTo-Json -Depth 20 -Compress
 Invoke-RestMethod -NoProxy -Method Post "$base/$endpoint" -ContentType 'application/json' -Body $body -TimeoutSec 420
}
foreach($model in $Models){
 if($model -notin @('gpt-oss:20b','gemma4:26b','gemma4:31b')){throw 'Unexpected model'}
 if((Invoke-RestMethod "$base/ps" -NoProxy).models.Count -gt 0){throw 'Unload other models first'}
 $info=Send-Local show @{model=$model}
 "$model $($info.capabilities -join ', ')"
 $opts=@{num_ctx=4096;num_predict=256;temperature=0;seed=42}
 $body=@{model=$model;stream=$false;options=$opts;think=$(if($model -like 'gpt*'){'low'}else{$false});messages=@(@{role='user';content='Say ready.'})}
 try{
  $warm=Send-Local chat $body
  $lines=Get-Content $log -Tail 1000
  $first=($lines | Select-String 'offloaded \d+/\d\d+ layers to GPU' | Select-Object -Last 1).LineNumber
  if(!$first){throw 'Missing model layout'}
  $lines=$lines[($first-1)..($first+6)]
  $layout=($lines | Select-String 'offloaded \d+/\d+ layers to GPU' | Select-Object -Last 1).Line
  $hostBuffers=($lines | Select-String 'CUDA_Host model buffer size' | Select-Object -Last 1).Line
  $fit=($lines | Select-String 'CUDA0 model buffer size' | Select-Object -First 1).Line
  $layout; $hostBuffers; $fit
  foreach($run in 1..3){
   $body.messages=@(@{role='user';content="Case $run. Write a Python function to allocate whole minutes among three hockey stations as evenly as possible, returning a list, and show five tests. Explain edge cases. Provide at least 350 words."})
   $data=[Net.Http.StringContent]::new(($body|ConvertTo-Json -Depth 8 -Compress),[Text.Encoding]::UTF8,'application/json')
   $req=$client.PostAsync("$base/chat",$data)
   $samples=@(do{
    $a=(& "$env:WINDIR\System32\nvidia-smi.exe" -i 0 --query-gpu=power.draw.instant,power.draw.average,temperature.gpu,fan.speed,utilization.gpu --format=csv,noheader,nounits) -split ',\s*'
    $sensor=[pscustomobject]@{Time=(Get-Date -Format o);Model=$model;Run=$run;Watts=[double]$a[0];Avg1s=[double]$a[1];C=[double]$a[2];FanPct=[int]$a[3];GpuPct=[int]$a[4];RPM0=[NvFans]::RPM(0);RPM1=[NvFans]::RPM(1)}
    if($sensor.C -ge 80 -or ($sensor.C -ge 70 -and ($sensor.RPM0 -le 0 -or $sensor.RPM1 -le 0))){$client.CancelPendingRequests();throw 'Cooling check stopped benchmark'}
    $sensor
    Start-Sleep -Milliseconds 100
   }until($req.IsCompleted))
   $samples | Export-Csv (Join-Path $PSScriptRoot "Power-$clock.csv") -Append
   $response=$req.GetAwaiter().GetResult()
   $r=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
   if (!$r.done -or !$r.eval_count){throw 'No completed response'}
   $free=[math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1MB,2)
   $vram=(& "$env:WINDIR\System32\nvidia-smi.exe" -i 0 --query-gpu=memory.used --format=csv,noheader,nounits)
   $row=[pscustomobject]@{Date=(Get-Date -Format o);Model=$model;Clock=$clock;Run=$run;Generated=$r.eval_count;TPS=[math]::Round(1e9*$r.eval_count/$r.eval_duration,2);Seconds=[math]::Round($r.eval_duration/1e9,2);FreeGiB=$free;UsedVRAMMiB=$vram;GPU=$layout;HostBuffer=$hostBuffers;Overflow=$fit}
   $row.PSObject.Properties.Remove('Overflow')
   $row | Add-Member NoteProperty DeviceBuffer $fit
   $row | Add-Member NoteProperty AvgWatts ([math]::Round(($samples.Watts|Measure-Object -Average).Average,2))
   $row | Export-Csv $out -Append
   "$model $run $($row.Generated) tokens $($row.TPS) t/s, $free GiB available, $vram MiB VRAM used"
  }
 } finally {Send-Local generate @{model=$model;keep_alive=0}|Out-Null}
 Start-Sleep -Seconds 2
}
