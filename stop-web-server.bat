@echo off
cd /d "%~dp0"
echo Stopping local web server on port 8090...
powershell -NoProfile -Command "$ownerPids = Get-NetTCPConnection -LocalPort 8090 -State Listen -ErrorAction SilentlyContinue | Select-Object -ExpandProperty OwningProcess -Unique; if (-not $ownerPids) { Write-Host 'No server listening on port 8090.'; exit 0 }; $stopped = $false; foreach ($ownerPid in $ownerPids) { $proc = Get-Process -Id $ownerPid -ErrorAction SilentlyContinue; if ($proc -and $proc.ProcessName -match '^(python|pythonw|py)$') { Stop-Process -Id $ownerPid -Force; Write-Host ('Stopped ' + $proc.ProcessName + ' (PID ' + $ownerPid + ')'); $stopped = $true } elseif ($proc) { Write-Host ('Skipped non-Python process ' + $proc.ProcessName + ' (PID ' + $ownerPid + ')') } }; if (-not $stopped) { Write-Host 'No Python server was stopped.' }"
pause
