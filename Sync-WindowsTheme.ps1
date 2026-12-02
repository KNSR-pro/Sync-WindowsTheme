<#
.SYNOPSIS
    Aligne VS Code et Windows Terminal sur le thème d'application Windows (clair / sombre).

.DESCRIPTION
    Lit la valeur de registre AppsUseLightTheme (1 = clair, 0 = sombre), puis met à jour :
      - VS Code          : "workbench.colorTheme" dans settings.json
      - Windows Terminal : "colorScheme" (profiles.defaults et profils qui le définissent)

    Les deux fichiers sont au format JSONC (commentaires, virgules finales) : ils ne sont donc
    PAS relus/réécrits via ConvertFrom-Json, ce qui détruirait les commentaires. Seules les
    lignes concernées sont modifiées, par expression régulière. Les deux applications
    rechargent leur settings.json à chaud.

    Avec -Watch, le script reste actif en mode événementiel (abonnement WMI sur la valeur
    de registre), sans boucle de scrutation.

.PARAMETER VSCodeSettingsPath
    settings.json de VS Code (par défaut : VS Code stable).
    Insiders : "$env:APPDATA\Code - Insiders\User\settings.json"
    VSCodium : "$env:APPDATA\VSCodium\User\settings.json"

.PARAMETER VSCodeLightTheme
    Thème VS Code en mode clair.

.PARAMETER VSCodeDarkTheme
    Thème VS Code en mode sombre.

.PARAMETER TerminalSettingsPath
    settings.json de Windows Terminal. Par défaut, les trois emplacements connus
    (Store, Preview, non empaqueté) sont essayés ; seuls ceux qui existent sont modifiés.

.PARAMETER TerminalLightScheme
    Jeu de couleurs Windows Terminal en mode clair (doit exister dans "schemes" ou être intégré).

.PARAMETER TerminalDarkScheme
    Jeu de couleurs Windows Terminal en mode sombre.

.PARAMETER SkipVSCode
    Ne pas toucher à VS Code.

.PARAMETER SkipTerminal
    Ne pas toucher à Windows Terminal.

.PARAMETER Watch
    Reste actif et réapplique les thèmes à chaque changement du réglage Windows.
    Si l'abonnement WMI échoue, le script retombe sur une scrutation périodique.

.PARAMETER SafetyCheckSeconds
    En mode -Watch, délai après lequel le thème est revérifié même sans événement reçu
    (les événements de registre WMI ne sont pas garantis à 100 %). Par défaut 300 s.

.EXAMPLE
    .\Sync-WindowsTheme.ps1

.EXAMPLE
    .\Sync-WindowsTheme.ps1 -Watch -VSCodeDarkTheme 'Monokai' -TerminalDarkScheme 'Campbell'

.EXAMPLE
    .\Sync-WindowsTheme.ps1 -SkipVSCode
#>

# Produit par Claude (Anthropic)

[CmdletBinding()]
param(
    [string]$VSCodeSettingsPath = (Join-Path $env:APPDATA 'Code\User\settings.json'),
    [string]$VSCodeLightTheme   = 'Default Light Modern',
    [string]$VSCodeDarkTheme    = 'Default Dark Modern',

    [string[]]$TerminalSettingsPath = @(
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'),
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\settings.json')
    ),
    [string]$TerminalLightScheme = 'One Half Light',
    [string]$TerminalDarkScheme  = 'One Half Dark',

    [switch]$SkipVSCode,
    [switch]$SkipTerminal,

    [switch]$Watch,
    [ValidateRange(10, 86400)]
    [int]$SafetyCheckSeconds = 300
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-WindowsAppTheme {
    # 1 = clair, 0 = sombre. Si la valeur est absente (Windows ancien), on considère "clair".
    $path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    $value = (Get-ItemProperty -Path $path -Name 'AppsUseLightTheme' -ErrorAction SilentlyContinue).AppsUseLightTheme
    if ($null -eq $value -or $value -eq 1) { 'Light' } else { 'Dark' }
}

function Set-JsoncStringValue {
    <#
        Remplace la valeur chaîne d'une clé dans un fichier JSONC, sans toucher au reste.
        Retourne Updated, UpToDate ou KeyNotFound.
        Seules les lignes non commentées de la forme  "clé": "valeur"  sont reconnues
        (une valeur objet, par ex. "colorScheme": { "light": ..., "dark": ... }, est ignorée).
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string]$Value,
        [switch]$All,              # toutes les occurrences au lieu de la première
        [switch]$InsertIfMissing   # ajoute la clé à la racine si absente
    )

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $content   = [System.IO.File]::ReadAllText($Path)

    $escaped = $Value.Replace('\', '\\').Replace('"', '\"')
    $pattern = '(?m)^(?<pre>[ \t]*"' + [regex]::Escape($Key) + '"[ \t]*:[ \t]*)"(?<val>(?:[^"\\]|\\.)*)"'
    $rx      = [regex]::new($pattern)
    $found   = @($rx.Matches($content))

    if ($found.Count -gt 0) {
        $concerned = if ($All) { $found } else { @($found[0]) }
        $pending   = @($concerned | Where-Object { $_.Groups['val'].Value -cne $escaped })
        if ($pending.Count -eq 0) { return 'UpToDate' }

        $evaluator = [System.Text.RegularExpressions.MatchEvaluator]{
            param($m) $m.Groups['pre'].Value + '"' + $escaped + '"'
        }
        $new = if ($All) { $rx.Replace($content, $evaluator) } else { $rx.Replace($content, $evaluator, 1) }
    }
    elseif ($InsertIfMissing) {
        $brace = $content.IndexOf('{')
        if ($brace -lt 0) { throw "Aucune accolade ouvrante trouvée dans '$Path'." }
        $nl  = if ($content.Contains("`r`n")) { "`r`n" } else { "`n" }
        $new = $content.Insert($brace + 1, "$nl    `"$Key`": `"$escaped`",")
    }
    else {
        return 'KeyNotFound'
    }

    [System.IO.File]::WriteAllText($Path, $new, $utf8NoBom)
    return 'Updated'
}

function Update-Theme {
    $mode = Get-WindowsAppTheme
    $isDark = ($mode -eq 'Dark')

    $targets = @()
    if (-not $SkipVSCode) {
        $targets += [pscustomobject]@{
            Name = 'VS Code'; Paths = @($VSCodeSettingsPath); Key = 'workbench.colorTheme'
            Value = $(if ($isDark) { $VSCodeDarkTheme } else { $VSCodeLightTheme })
            All = $false; Insert = $true
        }
    }
    if (-not $SkipTerminal) {
        $targets += [pscustomobject]@{
            Name = 'Windows Terminal'; Paths = $TerminalSettingsPath; Key = 'colorScheme'
            Value = $(if ($isDark) { $TerminalDarkScheme } else { $TerminalLightScheme })
            All = $true; Insert = $false
        }
    }

    foreach ($t in $targets) {
        $existing = @($t.Paths | Where-Object { Test-Path -LiteralPath $_ })
        if ($existing.Count -eq 0) {
            Write-Warning "$($t.Name) : aucun settings.json trouvé, ignoré."
            continue
        }

        foreach ($path in $existing) {
            try {
                $params = @{ Path = $path; Key = $t.Key; Value = $t.Value }
                if ($t.All)    { $params['All'] = $true }
                if ($t.Insert) { $params['InsertIfMissing'] = $true }
                $status = Set-JsoncStringValue @params

                switch ($status) {
                    'Updated'     { $label = 'mis à jour' }
                    'UpToDate'    { $label = 'déjà à jour' }
                    'KeyNotFound' { $label = "clé absente : ajoute une fois '$($t.Key)' sous profiles.defaults" }
                }
                Write-Host ("[{0:HH:mm:ss}] Windows : {1} | {2} : {3} = '{4}' ({5})" -f (Get-Date), $mode, $t.Name, $t.Key, $t.Value, $label)
            }
            catch {
                # Une erreur sur un fichier ne doit pas arrêter le mode -Watch ni les autres cibles.
                Write-Warning "$($t.Name) : échec sur '$path' : $($_.Exception.Message)"
            }
        }
    }
}

function Start-ThemeWatcher {
    $sourceId = 'WindowsThemeSync'
    $sid      = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value

    # Dans une requête WQL, les antislashs du chemin de clé doivent être doublés.
    $keyPath = "$sid\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize".Replace('\', '\\')
    $query   = "SELECT * FROM RegistryValueChangeEvent WHERE Hive='HKEY_USERS' " +
               "AND KeyPath='$keyPath' AND ValueName='AppsUseLightTheme'"

    $useEvents = $true
    try {
        Register-CimIndicationEvent -Namespace 'root\default' -Query $query -SourceIdentifier $sourceId | Out-Null
        Write-Host "Mode événementiel actif (revérification de sécurité toutes les $SafetyCheckSeconds s). Ctrl+C pour arrêter."
    }
    catch {
        $useEvents = $false
        Write-Warning "Abonnement WMI impossible ($($_.Exception.Message)) : repli sur une scrutation toutes les $SafetyCheckSeconds s."
    }

    try {
        $last = $null
        while ($true) {
            # On compare avec le dernier mode appliqué : les doublons d'événements sont sans effet.
            $current = Get-WindowsAppTheme
            if ($current -ne $last) {
                Update-Theme
                $last = $current
            }

            if ($useEvents) {
                $null = Wait-Event -SourceIdentifier $sourceId -Timeout $SafetyCheckSeconds
                Get-Event -SourceIdentifier $sourceId -ErrorAction SilentlyContinue | Remove-Event
            }
            else {
                Start-Sleep -Seconds $SafetyCheckSeconds
            }
        }
    }
    finally {
        if ($useEvents) { Unregister-Event -SourceIdentifier $sourceId -ErrorAction SilentlyContinue }
    }
}

if ($Watch) { Start-ThemeWatcher } else { Update-Theme }
