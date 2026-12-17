# 전체 테스트 실행기: 각 테스트 파일을 새 PowerShell 프로세스(-STA)로 격리 실행
param(
    [string]$TestDir = $PSScriptRoot,
    [string]$Filter = '*.Tests.ps1'
)

$ErrorActionPreference = 'Continue'

$files = @()
if (Test-Path -LiteralPath $TestDir) {
    $files = @(
        Get-ChildItem -LiteralPath $TestDir -Filter $Filter -File |
        Where-Object { -not $_.Name.StartsWith('_') } |
        Sort-Object -Property Name
    )
}

if ($files.Count -eq 0) {
    Write-Host 'RUN-ALL: no test files' -ForegroundColor Red
    exit 1
}

$passed = 0
$total = $files.Count

foreach ($file in $files) {
    $raw = @(& powershell -NoProfile -STA -ExecutionPolicy Bypass -File $file.FullName 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE

    $lines = New-Object System.Collections.ArrayList
    foreach ($item in $raw) {
        foreach ($part in ($item -split "`r?`n")) {
            [void]$lines.Add($part)
        }
    }

    $hasMarker = (@($lines | Where-Object { $_.Trim() -match '^ALL \d+ (?:.* )?CHECKS PASSED' }).Count -gt 0)
    if ($code -eq 0 -and $hasMarker) {
        $passed++
        continue
    }

    if ($code -eq 0 -and -not $hasMarker) {
        Write-Host "FAILED $($file.Name) (exit $code, no completion marker)" -ForegroundColor Red
    } else {
        Write-Host "FAILED $($file.Name) (exit $code)" -ForegroundColor Red
    }

    $failLines = @($lines | Where-Object { $_.TrimStart().StartsWith('FAIL ', [StringComparison]::Ordinal) })
    if ($failLines.Count -gt 0) {
        foreach ($line in $failLines) {
            Write-Host "    $($line.TrimStart())"
        }
    }

    $nonEmpty = @($lines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $tail = @($nonEmpty | Select-Object -Last 12)
    if ($tail.Count -gt 0) {
        if ($failLines.Count -gt 0) {
            Write-Host "    --- last $($tail.Count) lines ---"
        }
        foreach ($line in $tail) {
            Write-Host "    $line"
        }
    }
}

if ($passed -eq $total) {
    Write-Host "RUN-ALL: $passed/$total files passed" -ForegroundColor Green
    exit 0
} else {
    Write-Host "RUN-ALL: $passed/$total files passed" -ForegroundColor Red
    exit 1
}
