# Sync-WindowsTheme

Script PowerShell qui aligne **VS Code** et **Windows Terminal** sur le thème d'application de Windows (clair / sombre).

Il se combine bien avec [PowerToys Light Switch](https://learn.microsoft.com/fr-fr/windows/powertoys/light-switch) : Light Switch bascule le thème Windows (lever/coucher du soleil, heures fixes, raccourci), et ce script répercute le changement dans les deux applications.

## Fonctionnement

Le script lit `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\AppsUseLightTheme` (`1` = clair, `0` = sombre), puis modifie :

| Application      | Fichier                         | Clé modifiée           |
|------------------|---------------------------------|------------------------|
| VS Code          | `settings.json`                 | `workbench.colorTheme` |
| Windows Terminal | `settings.json` (Store, Preview, non empaqueté) | `colorScheme` |

Points de conception :

- Les deux fichiers sont au format **JSONC** (commentaires, virgules finales). Ils ne sont donc pas réécrits via `ConvertFrom-Json`, ce qui détruirait les commentaires : seules les lignes concernées sont remplacées par expression régulière.
- Les deux applications rechargent leur `settings.json` à chaud, sans redémarrage.
- Avec `-Watch`, le script est **événementiel** : abonnement WMI (`RegistryValueChangeEvent`) sur la valeur de registre, sans boucle de scrutation. Une revérification de sécurité a lieu toutes les 300 s par défaut, car les événements de registre WMI ne sont pas garantis à 100 %. Si l'abonnement WMI échoue, le script retombe sur une scrutation périodique.

## Prérequis

- Windows 10 / 11, Windows PowerShell 5.1 ou PowerShell 7.
- Pour suivre Light Switch : dans PowerToys, le réglage « Appliquer le mode sombre à » doit inclure les **applications**, sinon `AppsUseLightTheme` ne change pas.

## Utilisation

```powershell
Unblock-File .\Sync-WindowsTheme.ps1

.\Sync-WindowsTheme.ps1                    # une application ponctuelle
.\Sync-WindowsTheme.ps1 -Watch             # reste actif et suit les changements
.\Sync-WindowsTheme.ps1 -SkipVSCode        # Windows Terminal seul
.\Sync-WindowsTheme.ps1 -SkipTerminal      # VS Code seul
.\Sync-WindowsTheme.ps1 -Watch -VSCodeDarkTheme 'Monokai' -TerminalDarkScheme 'Campbell'
```

### Paramètres

| Paramètre              | Défaut                                   | Rôle |
|------------------------|------------------------------------------|------|
| `-VSCodeSettingsPath`  | `%APPDATA%\Code\User\settings.json`      | `settings.json` de VS Code (Insiders : `Code - Insiders`, VSCodium : `VSCodium`) |
| `-VSCodeLightTheme`    | `Default Light Modern`                   | Thème VS Code en mode clair |
| `-VSCodeDarkTheme`     | `Default Dark Modern`                    | Thème VS Code en mode sombre |
| `-TerminalSettingsPath`| 3 emplacements connus                    | `settings.json` de Windows Terminal (seuls les fichiers existants sont modifiés) |
| `-TerminalLightScheme` | `One Half Light`                         | Jeu de couleurs Windows Terminal en mode clair |
| `-TerminalDarkScheme`  | `One Half Dark`                          | Jeu de couleurs Windows Terminal en mode sombre |
| `-SkipVSCode`          |                                          | Ne pas toucher à VS Code |
| `-SkipTerminal`        |                                          | Ne pas toucher à Windows Terminal |
| `-Watch`               |                                          | Mode événementiel permanent |
| `-SafetyCheckSeconds`  | `300`                                    | Délai de revérification de sécurité en `-Watch` (10 à 86400) |

## Lancement automatique à l'ouverture de session

```powershell
$script   = "$env:USERPROFILE\Scripts\Sync-WindowsTheme.ps1"   # disque local, fichier débloqué
$action   = New-ScheduledTaskAction -Execute 'powershell.exe' `
            -Argument "-NoProfile -WindowStyle Hidden -File `"$script`" -Watch"
$trigger  = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) `
            -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName 'Sync-WindowsTheme' -Action $action -Trigger $trigger -Settings $settings
```

`-ExecutionTimeLimit ([TimeSpan]::Zero)` est nécessaire : sans lui, Windows arrête la tâche au bout de 72 h.

## Limites et précautions

- **Windows Terminal** : toutes les lignes `"colorScheme": "..."` sont remplacées (`profiles.defaults` et profils qui définissent la leur). La clé doit déjà exister : le script ne peut pas l'insérer proprement et le signale (« clé absente »). Une valeur de forme objet (`{ "light": ..., "dark": ... }`) est ignorée. Les noms de jeux de couleurs doivent être intégrés à Windows Terminal ou définis dans `schemes`.
- **VS Code** : seule la première occurrence de `workbench.colorTheme` est modifiée ; la clé est ajoutée en tête du fichier si elle est absente. Alternative native sans script : `window.autoDetectColorScheme` avec `workbench.preferredLightColorTheme` / `workbench.preferredDarkColorTheme`.
- **Politique d'exécution** : si le script est bloqué (`PSSecurityException`), commencer par `Unblock-File` et le placer sur un disque local. Si une GPO (`MachinePolicy`) impose `AllSigned`, il faut le signer avec un certificat de signature de code approuvé.
- Le script n'a pas été testé sur tous les environnements : essayer d'abord sur une copie des `settings.json`.

## Licence

[WTFPL](LICENSE) : fais-en ce que tu veux.

---

Script généré avec l'aide de Claude (Anthropic).
