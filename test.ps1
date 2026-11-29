param(
	[int]$IntervalSeconds = 10,
	[int]$TimeoutSeconds = 5,
	[string]$LogFile = (Join-Path $PSScriptRoot 'connection.log')
)

$targets = @(
	@{ Name = 'Internet'; Url = 'https://google.com' },
	@{ Name = 'Fritzbox router'; Url = 'http://192.168.178.1/' }
)

function Write-Log([string]$Message) {
	$line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
	Write-Host $line
	Add-Content -Path $LogFile -Value $line
}

function Test-Url([string]$Url, [int]$Timeout) {
	# Invoke-WebRequest's -TimeoutSec doesn't always abort a request that
	# stalls after it has started receiving data, so run it in a job and
	# enforce a hard wall-clock timeout from the outside as well.
	$job = Start-Job -ScriptBlock {
		param($Url, $Timeout)
		try {
			Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $Timeout -Method Get | Out-Null
			return $true
		} catch {
			# An HTTP error status (e.g. 401/404) still proves the host is reachable.
			return ($null -ne $_.Exception.Response)
		}
	} -ArgumentList $Url, $Timeout

	$completed = Wait-Job -Job $job -Timeout $Timeout
	if (-not $completed) {
		Stop-Job -Job $job -ErrorAction SilentlyContinue
		Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
		# Treat a hang as unreachable; the caller's state tracking already
		# logs this as a DOWN status change, so no separate log entry here.
		return $false
	}

	$result = Receive-Job -Job $job
	Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
	return [bool]$result
}

function Send-Beep {
	try {
		[Console]::Beep(1000, 400)
	} catch {
		Write-Host "`a" -NoNewline
	}
}

$state = @{}
Write-Log "Monitoring started (interval ${IntervalSeconds}s, log: $LogFile)"

while ($true) {
	foreach ($t in $targets) {
		$ok = Test-Url $t.Url $TimeoutSeconds
		if (-not $state.ContainsKey($t.Name) -or $state[$t.Name] -ne $ok) {
			$status = if ($ok) { 'UP' } else { 'DOWN' }
			$prefix = if ($state.ContainsKey($t.Name)) { 'CHANGED' } else { 'INITIAL' }
			Write-Log ('{0}: {1} ({2}) is {3}' -f $prefix, $t.Name, $t.Url, $status)
			if (-not $ok) { Send-Beep }
			$state[$t.Name] = $ok
		}
	}
	Start-Sleep -Seconds $IntervalSeconds
}
