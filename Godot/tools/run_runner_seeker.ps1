# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
[CmdletBinding()]
param(
	[Parameter(Mandatory = $true)]
	[ValidateSet('Preview', 'Server', 'Train', 'Check', 'Watch', 'Evaluate')]
	[string]$Mode,
	[string]$Godot = 'godot',
	[string]$Schola = '.venv/Scripts/schola.exe',
	[ValidateRange(1, 65535)]
	[int]$Port = 8000,
	[ValidateRange(1, 1000000)]
	[int]$Timesteps = 100000,
	[ValidateRange(1, 1000)]
	[int]$Episodes = 10,
	[int]$Seed = 42,
	[string]$Output = '',
	[string]$PolicyDirectory = '',
	[ValidateSet('original', 'shifted', 'rotated')]
	[string]$Layout = 'original',
	[ValidateSet('full', 'stationary', 'slow', 'open', 'fast', 'obstacles', 'duel')]
	[string]$Curriculum = 'full',
	[switch]$Windowed,
	[switch]$Headless,
	[switch]$Fast,
	[switch]$DryRun
)

if ($Mode -in @('Watch', 'Evaluate')) {
	$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
	Push-Location $repositoryRoot
	try {
		$godotExecutable = (Get-Command $Godot -ErrorAction Stop).Source
		if ($godotExecutable -match '\.exe$' -and $godotExecutable -notmatch '_console\.exe$') {
			$consoleExecutable = $godotExecutable -replace '\.exe$', '_console.exe'
			if (Test-Path -LiteralPath $consoleExecutable) { $godotExecutable = $consoleExecutable }
		}
		$watchArguments = @('--path', 'Godot', 'res://examples/runner_seeker/learned.tscn')
		if ($Headless -or $Mode -eq 'Evaluate') {
			$watchArguments = @('--headless', '--fixed-fps', '60') + $watchArguments
		}
		$watchArguments += @('--', '--learned', "--episodes=$Episodes", "--seed=$Seed", "--layout=$Layout")
		if ($PolicyDirectory) { $watchArguments += "--policy-directory=$([IO.Path]::GetFullPath($PolicyDirectory))" }
		if ($Mode -eq 'Evaluate') {
			if (-not $Output) { $Output = 'Godot/build/runner_seeker/eval_' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff') }
			$watchArguments += @('--evaluate', "--output=$([IO.Path]::GetFullPath($Output))")
		}
		Write-Host 'Using committed runner/seeker ONNX policies (no Python required).'
		if ($DryRun) { Write-Host ($watchArguments -join ' '); return }
		$logDirectory = Join-Path $repositoryRoot 'Godot/build/runner_seeker'
		New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
		New-Item -ItemType File -Path (Join-Path $repositoryRoot 'Godot/build/.gdignore') -Force | Out-Null
		$watchArguments = @('--log-file', (Join-Path $logDirectory ('playback_' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '.log'))) + $watchArguments
		& $godotExecutable @watchArguments
		if ($LASTEXITCODE -ne 0) { throw "Policy playback exited with code $LASTEXITCODE" }
	} finally { Pop-Location }
	return
}

$parameters = @{
	Mode = 'Server'
	Godot = $Godot
	Schola = $Schola
	Port = $Port
	Timesteps = $Timesteps
	Scene = 'res://examples/runner_seeker/main.tscn'
	OutputName = 'runner_seeker'
	Windowed = $Windowed
	Fast = $Fast
	DryRun = $DryRun
}
switch ($Mode) {
	'Preview' { $parameters.Windowed = $true; $parameters.SceneArguments = @("--curriculum=$Curriculum") }
	'Server' { $parameters.SceneArguments = @('--train', "--curriculum=$Curriculum") }
	'Train' {
		if ($Curriculum -ne 'full') {
			throw 'Use Godot/tools/train_runner_seeker.py for fixed-opponent curriculum training.'
		}
		$parameters.Mode = 'Train'
	}
	'Check' { $parameters.SceneArguments = @('--smoke-test', "--curriculum=$Curriculum"); $parameters.Windowed = $false }
}
& (Join-Path $PSScriptRoot 'run_multi_agent_smoke.ps1') @parameters
