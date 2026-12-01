# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
<#
Run Server and Train in separate terminals. See examples/multi_agent/README.md.
#>
[CmdletBinding()]
param(
	[Parameter(Mandatory = $true)]
	[ValidateSet('Server', 'Train')]
	[string]$Mode,
	[string]$Godot = 'godot',
	[string]$Schola = '.venv-smoke/Scripts/schola.exe',
	[ValidateRange(1, 65535)]
	[int]$Port = 8000,
	[ValidateRange(1, 1000000)]
	[int]$Timesteps = 1024,
	[string]$Scene = 'res://examples/multi_agent/smoke.tscn',
	[string[]]$SceneArguments = @(),
	[ValidateSet('multi_agent_smoke', 'runner_seeker')]
	[string]$OutputName = 'multi_agent_smoke',
	[switch]$Windowed,
	[switch]$Fast,
	[switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path

Push-Location $repositoryRoot
try {
	if ($Mode -eq 'Server') {
		$executable = $Godot
		# The GUI executable can detach from PowerShell and hide its diagnostics.
		$godotCommand = Get-Command $Godot -ErrorAction SilentlyContinue
		if ($godotCommand -and $godotCommand.Source -match '\.exe$' -and $godotCommand.Source -notmatch '_console\.exe$') {
			$consoleExecutable = $godotCommand.Source -replace '\.exe$', '_console.exe'
			if (Test-Path -LiteralPath $consoleExecutable) {
				$executable = $consoleExecutable
			}
		}
		$commandArguments = @('--path', 'Godot', $Scene)
		if (-not $Windowed) { $commandArguments = @('--headless') + $commandArguments }
		if ($Fast) { $commandArguments = @('--fixed-fps', '60') + $commandArguments }
		$commandArguments += @('--', "-ScholaPort=$Port") + $SceneArguments
	} else {
		$executable = $Schola
		$checkpointDirectory = Join-Path $repositoryRoot (
			'Godot/build/' + $OutputName + '/' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff')
		)
		$commandArguments = @(
			'rllib', 'train', 'ppo',
			'--timesteps', "$Timesteps",
			'--num-cpus', '1', '--num-gpus', '0', '--num-learners', '0',
			'--train-batch-size-per-learner', '256',
			'--minibatch-size', '64', '--num-epochs', '2',
			'--fcnet-hiddens', '64', '64',
			'--save-final-policy', '--checkpoint-dir', $checkpointDirectory,
			'editor', '--port', "$Port"
		)
		Write-Host "Checkpoint output: $checkpointDirectory"
	}

	Write-Host "Executable: $executable"
	Write-Host ('Arguments: ' + ($commandArguments -join ' '))
	if ($DryRun) { return }
	if (-not (Get-Command $executable -ErrorAction SilentlyContinue)) {
		throw "Cannot find '$executable'. Supply -Godot or -Schola with the executable path; see examples/multi_agent/README.md."
	}
	if ($Mode -eq 'Server') {
		# Build snapshots can contain complete project copies. Git ignores do not
		# stop Godot discovering their extensions and registering classes twice.
		$buildDirectory = Join-Path $repositoryRoot 'Godot/build'
		New-Item -ItemType Directory -Path $buildDirectory -Force | Out-Null
		$ignoreFile = Join-Path $buildDirectory '.gdignore'
		if (-not (Test-Path -LiteralPath $ignoreFile)) {
			New-Item -ItemType File -Path $ignoreFile | Out-Null
		}
		# Remove only cached extension paths into that now-ignored directory.
		$extensionList = Join-Path $repositoryRoot 'Godot/.godot/extension_list.cfg'
		if (Test-Path -LiteralPath $extensionList) {
			$extensions = @(Get-Content -LiteralPath $extensionList)
			$activeExtensions = @($extensions | Where-Object { $_ -notmatch '^res://build/' })
			if ($activeExtensions.Count -ne $extensions.Count) {
				Set-Content -LiteralPath $extensionList -Value $activeExtensions -Encoding UTF8
				Write-Host 'Removed cached extension entries from Godot/build/.'
			}
		}
	}
	& $executable @commandArguments
	if ($LASTEXITCODE -ne 0) {
		throw "$Mode exited with code $LASTEXITCODE. Review the output above."
	}
} finally {
	Pop-Location
}
