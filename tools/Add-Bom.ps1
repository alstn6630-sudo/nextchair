# Adds UTF-8 BOM to every .ps1 so Windows PowerShell 5.1 reads Korean text correctly. Run after editing scripts.
Get-ChildItem (Split-Path $PSScriptRoot -Parent) -Recurse -Filter *.ps1 | ForEach-Object {
    $b = [IO.File]::ReadAllBytes($_.FullName)
    if (-not ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB)) {
        $t = [Text.Encoding]::UTF8.GetString($b)
        [IO.File]::WriteAllText($_.FullName, $t, (New-Object Text.UTF8Encoding($true)))
    }
}
