# 공통 테스트 하네스 (dot-sourcing 전용: . (Join-Path $PSScriptRoot '_Harness.ps1') [-Strict])
param([switch]$Strict)

$ErrorActionPreference = 'Stop'
if ($Strict) {
    Set-StrictMode -Version 3.0
}

$script:HarnessCount = 0
$script:HarnessFail = 0
$script:HarnessRoots = New-Object System.Collections.ArrayList
$script:HarnessRepoRoot = Split-Path $PSScriptRoot -Parent

# 숫자형 여부 판별 (PSObject 래핑을 투과하는 -is 사용)
function Test-HarnessNumeric($Value) {
    return ($Value -is [byte]) -or ($Value -is [sbyte]) -or
           ($Value -is [int16]) -or ($Value -is [uint16]) -or
           ($Value -is [int32]) -or ($Value -is [uint32]) -or
           ($Value -is [int64]) -or ($Value -is [uint64]) -or
           ($Value -is [single]) -or ($Value -is [double]) -or
           ($Value -is [decimal])
}

# PSObject 래핑 해제 (PSCustomObject는 유지, 일반 값/객체는 BaseObject 반환)
function Unwrap-HarnessValue($Value) {
    if ($null -eq $Value) { return $null }
    $base = $Value.PSObject.BaseObject
    if ($null -ne $base -and -not ($base -is [System.Management.Automation.PSCustomObject])) {
        return ,$base
    }
    return ,$Value
}

# 값의 종류 판별: 'null' | 'list' | 'scalar'
function Get-HarnessValueKind($Value) {
    if ($null -eq $Value) { return 'null' }
    if (($Value -is [System.Array]) -and ($Value.Rank -gt 1)) { return 'scalar' }
    if (($Value -is [System.Collections.IList]) -and -not ($Value -is [string])) { return 'list' }
    return 'scalar'
}

# 엄격(기본) 또는 레거시(-Loose) 동등성 비교
function Test-ValueEqual($Actual, $Expected, [switch]$Loose) {
    if ($Loose) {
        return (($Actual -join ',') -eq ($Expected -join ','))
    }

    $Actual = Unwrap-HarnessValue $Actual
    $Expected = Unwrap-HarnessValue $Expected

    $ak = Get-HarnessValueKind $Actual
    $ek = Get-HarnessValueKind $Expected
    if ($ak -ne $ek) { return $false }

    if ($ak -eq 'null') { return $true }

    if ($ak -eq 'list') {
        $al = [System.Collections.IList]$Actual
        $el = [System.Collections.IList]$Expected
        if ($al.Count -ne $el.Count) { return $false }
        for ($i = 0; $i -lt $al.Count; $i++) {
            if (-not (Test-ValueEqual $al[$i] $el[$i])) { return $false }
        }
        return $true
    }

    # scalar vs scalar
    if ((Test-HarnessNumeric $Actual) -and (Test-HarnessNumeric $Expected)) {
        try {
            return ([decimal]$Actual -eq [decimal]$Expected)
        } catch {
            return ([double]$Actual -eq [double]$Expected)
        }
    }

    if (($Actual -is [bool]) -or ($Expected -is [bool])) {
        return (($Actual -is [bool]) -and ($Expected -is [bool]) -and ($Actual -eq $Expected))
    }

    if (($Actual -is [string]) -or ($Expected -is [string])) {
        if (-not (($Actual -is [string]) -and ($Expected -is [string]))) { return $false }
        return [string]::Equals($Actual, $Expected, [StringComparison]::Ordinal)
    }

    if ($Actual.GetType() -ne $Expected.GetType()) { return $false }
    return [object]::Equals($Actual, $Expected)
}

# FAIL 메시지 출력용 값 포맷
function Format-TestValue($Value) {
    $Value = Unwrap-HarnessValue $Value
    if ($null -eq $Value) { return '$null' }
    if ($Value -is [string]) { return "'" + $Value + "'" }
    if ($Value -is [bool]) {
        if ($Value) { return '$true' }
        return '$false'
    }
    if (Test-HarnessNumeric $Value) {
        return "$Value ($($Value.GetType().Name))"
    }
    if ((Get-HarnessValueKind $Value) -eq 'list') {
        $list = [System.Collections.IList]$Value
        $parts = New-Object System.Collections.ArrayList
        for ($i = 0; $i -lt $list.Count; $i++) {
            [void]$parts.Add((Format-TestValue $list[$i]))
        }
        return '@(' + ($parts -join ', ') + ')'
    }
    return "$Value ($($Value.GetType().Name))"
}

# 단일 단언(assertion) 수행 및 실패 출력
function T([string]$Name, $Actual, $Expected, [switch]$Loose) {
    $script:HarnessCount++
    if (-not (Test-ValueEqual $Actual $Expected -Loose:$Loose)) {
        $script:HarnessFail++
        if ($Loose) {
            $e = $Expected -join ','
            $a = $Actual -join ','
        } else {
            $e = Format-TestValue $Expected
            $a = Format-TestValue $Actual
        }
        Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red
    }
}

# 격리된 임시 앱 루트 생성 (기본 설정 및 코드만 복사, 대용량 바이너리 제외)
function New-TestRoot([switch]$UserConfig) {
    $dest = Join-Path ([IO.Path]::GetTempPath()) ('nctest_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dest -Force | Out-Null

    foreach ($dir in @('core', 'io', 'ui')) {
        $srcDir = Join-Path $script:HarnessRepoRoot $dir
        if (Test-Path $srcDir) {
            Copy-Item -Path $srcDir -Destination $dest -Recurse -Force | Out-Null
        }
    }

    # tools 복사 (tools\cua-driver 내 대용량 바이너리 확장자 제외)
    $destTools = Join-Path $dest 'tools'
    New-Item -ItemType Directory -Path $destTools -Force | Out-Null
    $srcTools = Join-Path $script:HarnessRepoRoot 'tools'
    if (Test-Path $srcTools) {
        foreach ($item in @(Get-ChildItem -Path $srcTools)) {
            if ($item.Name -ieq 'cua-driver') { continue }
            Copy-Item -Path $item.FullName -Destination $destTools -Recurse -Force | Out-Null
        }
    }

    $destCua = Join-Path $destTools 'cua-driver'
    New-Item -ItemType Directory -Path $destCua -Force | Out-Null
    $srcCua = Join-Path $srcTools 'cua-driver'
    if (Test-Path $srcCua) {
        $srcCuaPrefix = (Get-Item $srcCua).FullName.TrimEnd('\') + '\'
        $skipExt = @('.exe', '.dll', '.node', '.h')
        foreach ($entry in @(Get-ChildItem -Path $srcCua -Recurse)) {
            $rel = $entry.FullName.Substring($srcCuaPrefix.Length)
            $target = Join-Path $destCua $rel
            if ($entry.PSIsContainer) {
                New-Item -ItemType Directory -Path $target -Force | Out-Null
            } elseif ($skipExt -notcontains $entry.Extension) {
                $parentDir = Split-Path $target -Parent
                if (-not (Test-Path $parentDir)) {
                    New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
                }
                Copy-Item -Path $entry.FullName -Destination $target -Force | Out-Null
            }
        }
    }

    # config 기본 파일만 복사 (사용자 설정 파일 제외)
    $destCfg = Join-Path $dest 'config'
    New-Item -ItemType Directory -Path $destCfg -Force | Out-Null
    $srcCfg = Join-Path $script:HarnessRepoRoot 'config'
    if (Test-Path $srcCfg) {
        foreach ($f in @(Get-ChildItem -Path $srcCfg -Filter '*.default.json' -File)) {
            Copy-Item -Path $f.FullName -Destination $destCfg -Force | Out-Null
        }
        foreach ($name in @('holidays.json', 'treatments.json')) {
            $srcFile = Join-Path $srcCfg $name
            if (Test-Path $srcFile) {
                Copy-Item -Path $srcFile -Destination $destCfg -Force | Out-Null
            }
        }
    }

    # 사용자 설정 파일 흉내: default에서 복사 (실제 사용자 파일은 절대 쓰지 않음)
    if ($UserConfig) {
        foreach ($n in @('settings', 'doctors', 'update')) {
            $d = Join-Path $destCfg ($n + '.default.json')
            if (Test-Path $d) { Copy-Item -Path $d -Destination (Join-Path $destCfg ($n + '.json')) -Force | Out-Null }
        }
    }

    # 루트 실행 스크립트 복사
    foreach ($name in @('NextChair.cmd', 'run.cmd', 'Restore-Previous.cmd', 'README.md')) {
        $srcFile = Join-Path $script:HarnessRepoRoot $name
        if (Test-Path $srcFile) {
            Copy-Item -Path $srcFile -Destination $dest -Force | Out-Null
        }
    }

    [void]$script:HarnessRoots.Add($dest)
    return $dest
}

# 테스트용 고유 뮤텍스/락 이름 생성
function New-TestLockName {
    return 'Local\nextchair-test-' + [guid]::NewGuid().ToString('N').ToLowerInvariant()
}

# 임시 루트 정리 및 최종 테스트 결과 요약 출력 후 종료
function Complete-Tests([string]$Label = '') {
    foreach ($dir in @($script:HarnessRoots)) {
        if ($null -ne $dir -and $dir -ne '') {
            try {
                if (Test-Path $dir) {
                    Remove-Item -LiteralPath $dir -Recurse -Force
                }
            } catch {
                # 정리 실패 무시
            }
        }
    }

    if ($script:HarnessCount -eq 0) {
        Write-Host 'NO CHECKS RAN' -ForegroundColor Red
        exit 1
    } elseif ($script:HarnessFail -gt 0) {
        Write-Host "$($script:HarnessFail) of $($script:HarnessCount) FAILED" -ForegroundColor Red
        exit 1
    } else {
        if ([string]::IsNullOrWhiteSpace($Label)) {
            Write-Host "ALL $($script:HarnessCount) CHECKS PASSED" -ForegroundColor Green
        } else {
            Write-Host "ALL $($script:HarnessCount) $($Label.Trim()) CHECKS PASSED" -ForegroundColor Green
        }
        exit 0
    }
}
