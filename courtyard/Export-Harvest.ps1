#Requires -Version 7.0
<#
Export a new, self-contained batch of Harvest Courtyard TGA textures.
The -Recompile switch reads the .sbs graphs. The default uses the bundled .sbsar files.
Use a fresh absolute destination, and a directory containing sbsrender.exe.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$DesignerDir,
    [Parameter(Mandatory)][string]$Destination,
    [ValidateSet('Roof','Wood','Earth')][string[]]$Materials = @('Roof','Wood','Earth'),
    [ValidateSet(256,512,1024,2048,4096)][int]$Size = 2048,
    [int]$Seed = 0,
    [hashtable]$Set = @{},
    [switch]$Recompile
)
$ErrorActionPreference = 'Stop'
if (-not [IO.Path]::IsPathFullyQualified($Destination)) { throw 'Use an absolute destination.' }
if (Test-Path -LiteralPath $Destination) { throw 'Choose a new destination. Existing folders are protected.' }
if ($Set.Count -and $Materials.Count -ne 1) { throw 'Use -Set with exactly one material.' }
if (@($Materials | Sort-Object -Unique).Count -ne $Materials.Count) { throw 'Duplicate material.' }
$bin = (Resolve-Path -LiteralPath $DesignerDir).Path
$renderer = (Resolve-Path -LiteralPath (Join-Path $bin 'sbsrender.exe')).Path
if ($Recompile) {
    $compiler = (Resolve-Path -LiteralPath (Join-Path $bin 'sbscooker.exe')).Path
    $packages = (Resolve-Path -LiteralPath (Join-Path $bin 'resources/packages')).Path.Replace('\','/')
}
$src = Join-Path $PSScriptRoot 'source'
$maps = [ordered]@{ basecolor = 'BC'; normal_dx = 'N'; RMAH = 'RMAH' }
$bits = [int][Math]::Log2($Size)
$target = [IO.Path]::GetFullPath($Destination)
New-Item -Path $target -ItemType Directory | Out-Null
$logs = New-Item -Path (Join-Path $target 'logs') -ItemType Directory
Push-Location -LiteralPath $target
try {
    foreach ($requested in $Materials) {
        $mat = @('Roof','Wood','Earth') | Where-Object { $_ -eq $requested }
        $graph = "HC_$mat"
        $job = (New-Item -Path (Join-Path $logs.FullName $graph) -ItemType Directory).FullName
        $archive = Join-Path $src "$graph.sbsar"
        if ($Recompile) {
            $sbs = (Resolve-Path -LiteralPath (Join-Path $src "$graph.sbs")).Path
            & $compiler --alias "sbs://$packages" --output-path $job $sbs *> (Join-Path $job 'compile.log')
            if ($LASTEXITCODE) { throw "Compile failed for $mat. Read $job/compile.log" }
            $archive = Join-Path $job "$graph.sbsar"
        }
        $info = & $renderer info $archive
        if ($LASTEXITCODE) { throw "Cannot inspect $archive" }
        $info | Set-Content -LiteralPath (Join-Path $job 'parameters.txt') -Encoding utf8NoBOM
        $opts = @('render',$archive,'--engine','sse2','--input-graph',"pkg://$graph",'--output-path',$job,'--output-name','{outputNodeName}','--output-format','tga','--output-bit-depth','8','--set-value',('$outputsize@' + $bits + ',' + $bits),'--set-value',('$randomseed@' + $Seed))
        foreach ($o in $maps.Keys) { $opts += @('--input-graph-output',$o) }
        foreach ($key in $Set.Keys) {
            if ($key -cnotmatch '^[A-Za-z][A-Za-z0-9_]*$' -or -not ($info -cmatch ("^\s*INPUT\s+" + [regex]::Escape($key) + "\s+"))) {
                throw "Unknown input $key. Read $job/parameters.txt"
            }
            $v = [Convert]::ToString($Set[$key],[Globalization.CultureInfo]::InvariantCulture)
            if ($v -notmatch '^-?\d+(\.\d+)?$') { throw 'Only numeric controls are supported.' }
            $opts += @('--set-value',($key+'@'+$v))
        }
        & $renderer @opts *> (Join-Path $job 'render.log')
        if ($LASTEXITCODE) { throw "Render failed for $mat. Read $job/render.log" }
        foreach ($o in $maps.Keys) {
            $path = Join-Path $job "$o.tga"
            [byte[]]$header = Get-Content -LiteralPath $path -AsByteStream -TotalCount 18
            $width = [BitConverter]::ToUInt16($header,12)
            $height = [BitConverter]::ToUInt16($header,14)
            if ($width -ne $Size -or $height -ne $Size -or ($o -eq 'RMAH' -and $header[16] -ne 32)) { throw "Invalid size or bit depth for $path" }
            $out = Join-Path $target ("T_" + $mat + "_" + $maps[$o] + ".tga")
            [IO.File]::Move($path,$out,$false)
            Get-FileHash -LiteralPath $out -Algorithm SHA256 | Select-Object Path,Hash
        }
    }
} finally { Pop-Location }

