# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
[CmdletBinding()]
param(
	[Parameter(Mandatory = $true)]
	[ValidateSet('Preview', 'Server', 'Train', 'Check', 'Watch')]
	[string]$Mode,
	[string]$Godot = 'godot',
	[string]$Schola = '.venv/Scripts/schola.exe',
	[ValidateRange(1, 65535)]
	[int]$Port = 8000,
	[ValidateRange(1, 1000000)]
	[int]$Timesteps = 100000,
	[ValidateRange(1, 1000)]
	[int]$Episodes = 10,
	[ValidateSet('full', 'stationary', 'slow', 'open', 'fast', 'obstacles', 'duel')]
	[string]$Curriculum = 'full',
	[switch]$Windowed,
	[switch]$Fast,
	[switch]$DryRun
)

if ($Mode -eq 'Watch') {
	$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
	Push-Location $repositoryRoot
	try {
		$selection = Get-Content 'Godot/build/runner_seeker/latest_curriculum.json' -Raw | ConvertFrom-Json
		$godotExecutable = (Get-Command $Godot -ErrorAction Stop).Source
		if ($godotExecutable -match '\.exe$' -and $godotExecutable -notmatch '_console\.exe$') {
			$consoleExecutable = $godotExecutable -replace '\.exe$', '_console.exe'
			if (Test-Path -LiteralPath $consoleExecutable) { $godotExecutable = $consoleExecutable }
		}
		$watchOutput = 'Godot/build/runner_seeker/watch_' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff')
		$watchArguments = @('Godot/tools/train_runner_seeker.py', 'eval', '--godot', $godotExecutable,
			'--stage', $selection.stage, '--resume', $selection.checkpoint,
			'--episodes', "$Episodes", '--windowed', '--output', $watchOutput, '--port', "$Port")
		foreach ($role in @('runner', 'seeker')) {
			if ($selection.PSObject.Properties.Name -contains ($role + '_speed')) {
				$watchArguments += ('--' + $role + '-speed')
				$watchArguments += [string]$selection.($role + '_speed')
			}
		}
		Write-Host ('Watching selected policy pair: ' + $selection.checkpoint)
		if ($DryRun) { Write-Host ($watchArguments -join ' '); return }
		& './.venv/Scripts/python.exe' @watchArguments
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
