@echo off
setlocal
set "MC_LAUNCHER=%~f0"
powershell.exe -NoProfile -Command "$src=[IO.File]::ReadAllText($env:MC_LAUNCHER); & ([scriptblock]::Create(($src -split '(?m)^# POWERSHELL\r?$',2)[1]))"
set "result=%errorlevel%"
if not "%result%"=="0" pause
exit /b %result%
# POWERSHELL
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = Split-Path $env:MC_LAUNCHER
$servers = Join-Path $root 'Servers'
$local = Join-Path $root '.mc'
$legacy = Join-Path $root 'Server'
$selected = Join-Path $local 'selected.txt'
foreach ($dir in @("$local\git\cmd","$local\lfs")) {
    if (Test-Path -LiteralPath $dir) { $env:Path = "$dir;$env:Path" }
}

function Ask($label, [string]$suggestion = '') {
    if ($suggestion) { $label += " (Enter for $suggestion)" }
    $value = Read-Host $label
    if ($null -eq $value) { throw 'Input closed.' }
    if (!$value.Trim()) { return $suggestion }
    return $value.Trim()
}

function Approve($question) {
    Write-Host $question
    return (Ask 'Y to approve, Enter to cancel') -in @('y','yes')
}

function Folder($path) {
    [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($path)) | Out-Null
}

function Save-Json($file,$data) {
    $data | ConvertTo-Json | Set-Content -LiteralPath "$file.tmp" -Encoding UTF8
    Move-Item -LiteralPath "$file.tmp" -Destination $file -Force
}

function Read-Json($path) {
    Get-Content -Raw -LiteralPath $path | ConvertFrom-Json
}

function File-Hash($path) {
    $stream = [IO.File]::OpenRead($path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') }
    finally { $stream.Dispose(); $sha.Dispose() }
}
function Wait-Install($process,$message) {
    $i = 0
    $frames = '|/-\'
    while (!$process.WaitForExit(150)) {
        if (![Console]::IsOutputRedirected) {
            [Console]::Write(("{0}  {1} {2} " -f [char]13,$frames[$i % 4],$message))
            $i++
        }
    }
    $process.WaitForExit()
    if ($i) { [Console]::Write(("{0}{1}{0}" -f [char]13,(' ' * ($message.Length+7)))) }
}

function Download($url,$dest,$hash) {
    if ($hash -notmatch '^[a-f0-9]{64}$') { throw 'Download checksum missing.' }
    if ((Test-Path -LiteralPath $dest) -and (File-Hash $dest) -eq $hash) { return }
    & curl.exe --fail --location --progress-bar --show-error --retry 3 --proto '=https' --proto-redir '=https' --output "$dest.part" $url
    if ($LASTEXITCODE -or (File-Hash "$dest.part") -ne $hash) {
        throw 'Download failed verification. Try again.'
    }
    Move-Item -LiteralPath "$dest.part" -Destination $dest -Force
}

function Java-Version($mc) {
    if ($mc -isnot [string]) { throw 'Invalid Minecraft version.' }
    if ($mc -match '^1\.(7\.10|(?:[89]|1[0-6])(?:\.\d+)?)$') { return 8 }
    if ($mc -match '^1\.(17|18|19)(\.\d+)?$|^1\.20(\.[1-4])?$') { return 17 }
    if ($mc -match '^1\.20\.[56]$|^1\.21(\.\d+)?$') { return 21 }
    if ($mc -match '^26\.\d+(\.\d+)?$') { return 25 }
    throw "Unsupported Minecraft version $mc."
}

function Confirm-Download($what) {
    if (!(Approve "Download ${what}?")) { throw [OperationCanceledException]::new('Cancelled.') }
}

function Select-Forge {
    Confirm-Download 'the Minecraft version list from Forge'
    $url = 'https://files.minecraftforge.net/net/minecraftforge/forge/promotions_slim.json'
    $promos = (Invoke-RestMethod $url).promos
    $available = foreach ($key in $promos.PSObject.Properties.Name) {
        if ($key -notmatch '^(\d+\.\d+(?:\.\d+)?)-(latest|recommended)$') { continue }
        $v = $Matches[1]
        try { Java-Version $v | Out-Null } catch { continue }
        $v
    }
    $versions = @($available | Sort-Object { [version]$_ } -Descending -Unique)
    if (!$versions.Count) { throw 'No compatible Forge versions found.' }
    for ($i=0; $i -lt $versions.Count; $i+=7) {
        $last = [Math]::Min($i+6,$versions.Count-1)
        Write-Host (($versions[$i..$last] | ForEach-Object { $_.PadRight(9) }) -join '')
    }
    $mc = Ask 'Minecraft version'
    if ($mc -notin $versions) { throw 'Enter a listed version, for example 1.20.1.' }
    $build = $promos."$mc-recommended"
    if (!$build) { $build = $promos."$mc-latest" }
    $build = Ask 'Forge version' $build
    Forge-File $mc $build | Out-Null
    return @{minecraft=$mc;forge=$build}
}

function Get-Java($mc, [switch]$Approved) {
    $major = Java-Version $mc
    $path = "$root\Java$major"
    if (!(Test-Path -LiteralPath "$path\bin\java.exe")) {
        if (!$Approved) { Confirm-Download "Java $major from Adoptium" }
        Write-Host "Downloading Java $major..."
        $url = "https://api.adoptium.net/v3/assets/latest/$major/hotspot?architecture=x64&image_type=jre&os=windows"
        $pkg = (Invoke-RestMethod $url)[0].binary.package
        if ($pkg.link -notmatch '^https://github.com/adoptium/temurin') { throw 'Unexpected Java download source.' }
        $zip = "$local\java$major.zip"
        Download $pkg.link $zip $pkg.checksum
        $temp = "$local\jre-$([guid]::NewGuid())"
        Folder $temp
        & tar.exe -xf $zip -C $temp
        if ($LASTEXITCODE) { throw 'Java extraction failed.' }
        $jre = Get-ChildItem -LiteralPath $temp -Directory | Select-Object -First 1
        if (!$jre -or !(Test-Path -LiteralPath "$($jre.FullName)\bin\java.exe") -or (Test-Path -LiteralPath $path)) {
            throw "Check the Java folder at $path."
        }
        Move-Item -LiteralPath $jre.FullName -Destination $path
        Remove-Item -LiteralPath $zip
    }
    return "$path\bin\java.exe"
}

function Forge-File($mc,$build) {
    if ($build -isnot [string] -or $build -notmatch '^\d+(\.\d+){2,3}$') { throw 'Invalid Forge build.' }
    if ((Java-Version $mc) -eq 8) {
        foreach ($suffix in @('', '-universal', "-$mc", "-$mc-universal")) {
            $jar = "forge-$mc-$build$suffix.jar"
            if (Test-Path -LiteralPath $jar) { return $jar }
        }
        return "forge-$mc-$build.jar"
    }
    return "libraries/net/minecraftforge/forge/$mc-$build/win_args.txt"
}

function Confirm-Forge($info) {
    $major = Java-Version $info.minecraft
    $packages = "Forge $($info.forge), Minecraft $($info.minecraft) and libraries"
    if (!(Test-Path -LiteralPath "$root\Java$major\bin\java.exe")) { $packages = "Java $major, $packages" }
    Confirm-Download $packages
}

function Install-Forge($info, [switch]$Approved) {
    $mc = $info.minecraft
    $build = $info.forge
    $target = Forge-File $mc $build
    if ((Test-Path -LiteralPath $target) -and (Test-Path -LiteralPath ".installed-$mc-$build")) {
        Get-Java $mc | Out-Null
        return
    }
    if (!$Approved) { Confirm-Forge $info }
    $java = Get-Java $mc -Approved
    Write-Host "Installing Forge $build for Minecraft $mc..."
    $id = "$mc-$build"
    $maven = 'https://maven.minecraftforge.net/net/minecraftforge/forge'
    if ([version]$mc -lt [version]'1.13') {
        $catalog = (Invoke-RestMethod "$maven/maven-metadata.xml").metadata.versioning.versions.version
        if ($id -notin $catalog -and "$id-$mc" -in $catalog) { $id = "$id-$mc" }
    }
    $url = "$maven/$id/forge-$id-installer.jar"
    $hash = ([string](Invoke-RestMethod "$url.sha256")).Trim()
    $installer = "$local\forge-$mc-$build.jar"
    Download $url $installer $hash
    $log = "$local\install.log"
    $p = Start-Process -FilePath $java -ArgumentList @('-jar',('"' + $installer + '"'),'--installServer') -WorkingDirectory (Get-Location).Path -WindowStyle Hidden -PassThru -RedirectStandardOutput $log -RedirectStandardError "$local\install-errors.log"
    Wait-Install $p 'Installing Forge'
    $target = Forge-File $mc $build
    if ($p.ExitCode -or !(Test-Path -LiteralPath $target) -or !(Select-String -LiteralPath $log -SimpleMatch 'successfully' -Quiet)) {
        throw "Forge setup failed. Check $log and start again to retry."
    }
    Set-Content -LiteralPath ".installed-$mc-$build" -Value $build
    Folder 'mods'
}

function Select-Name($name) {
    if (!(Server-Branch $name) -or $name -match '^(con|prn|aux|nul|com\d|lpt\d|RLCraft-legacy)$') {
        throw 'Use a short name with letters, numbers, hyphens or underscores.'
    }
    if (Test-Path -LiteralPath "$servers\$name") { throw 'That name is already in use.' }
}

function New-Server {
    $name = Ask 'Server name'
    Select-Name $name
    $info = Select-Forge
    Confirm-Forge $info
    Folder "$servers\$name"
    Set-Location -LiteralPath "$servers\$name"
    Save-Json '.mcserver.json' $info
    $name | Set-Content -LiteralPath $selected -Encoding UTF8
    Install-Forge $info -Approved
    Write-Host 'Forge is ready. No mods are included.'
    Write-Host 'For a modded world, choose M and add your mods before the first start.'
}

function Tail-IP {
    $cmd = Get-Command tailscale.exe -ErrorAction SilentlyContinue
    $ts = "$env:ProgramFiles\Tailscale\tailscale.exe"
    if ($cmd) { $ts = $cmd.Source }
    if (!(Test-Path -LiteralPath $ts)) { return }
    try {
        $status = & $ts status --json 2>$null | ConvertFrom-Json
        if ($status.BackendState -ne 'Running') { return }
        $ip = & $ts ip -4 2>$null | Select-Object -First 1
        if ($LASTEXITCODE -eq 0 -and $ip -match '^100\.\d+\.\d+\.\d+$') { return $ip }
    } catch {}
}

function Show-Network($ip) {
    Write-Host "  Tailscale IP    $ip"
    Write-Host '  Invite friends to your Tailscale network (tailnet) at https://login.tailscale.com/admin/users'
    Write-Host '  Once everyone is connected to the same tailnet, host the server and send the Friends address.'
}

function Setup-Network {
    $ip = Tail-IP
    if ($ip) { Show-Network $ip; return }
    $exe = "$env:ProgramFiles\Tailscale\tailscale.exe"
    if (!(Test-Path -LiteralPath $exe)) {
        if (!(Get-Command winget.exe -ErrorAction SilentlyContinue)) { throw "Install Tailscale at https://tailscale.com/download/windows" }
        Confirm-Download 'and install Tailscale on this PC'
        & winget.exe install --id Tailscale.Tailscale --exact --source winget
        if (!(Test-Path -LiteralPath $exe)) { throw 'Install Tailscale from https://tailscale.com/download/windows and sign in.' }
    }
    & $exe up
    $ip = Tail-IP
    if (!$ip) { throw 'Finish signing in to Tailscale first.' }
    Show-Network $ip
}

$script:gitOptions = @()

function Git-Run {
    $options = $script:gitOptions
    $result = & git @options @args
    if ($LASTEXITCODE) {
        if ($args[0] -in @('ls-remote','fetch','clone','push') -or ($args[0] -eq 'lfs' -and $args[1] -eq 'pull')) {
            Write-Host 'Check your connection and the repository URL. For GitHub access errors, use G to sign in.'
            Write-Host 'Use the account that accepted the invitation. Uploads require write access.'
        }
        throw "Git $($args[0]) failed."
    }
    return $result
}

function Use-GitManager {
    # Limit the helper override to GitHub commands run by this launcher.
    $script:gitOptions = @('-c','credential.https://github.com.helper=','-c','credential.https://github.com.helper=manager')
}

function Connect-GitHub {
    Write-Host 'Use the GitHub account with write access to your group repository.'
    $user = Ask 'GitHub username (Enter to cancel)'
    if (!$user) { return }
    if ($user -notmatch '^[a-z0-9][a-z0-9-]{0,38}$') { throw 'Enter a GitHub username only.' }
    Check-Git
    if (!$script:hasManager) {
        if (Test-Path "$local\git\cmd\git.exe") { throw 'Update Git for Windows with Git Credential Manager.' }
        Install-GitTool 'git'
        $env:Path = "$local\git\cmd;$env:Path"
        Check-Git
        if (!$script:hasManager) { throw 'Git Credential Manager is unavailable.' }
    }
    Write-Host "Sign in as $user in the browser, then return here."
    & git credential-manager github login --browser --username $user --force
    if ($LASTEXITCODE) { throw 'Sign-in did not finish. Use G to try again.' }
    Use-GitManager
    $script:gitOptions += @('-c',"credential.https://github.com.username=$user")
    Write-Host "Using $user for this session. Choose your previous action again."
}

function Install-GitTool($tool) {
    if ($tool -eq 'git') {
        $repo = 'git-for-windows/git'
        $pattern = '^PortableGit-[\d.]+-64-bit\.7z\.exe$'
        $label = 'portable Git for Windows with Git LFS'
    } else {
        $repo = 'git-lfs/git-lfs'
        $pattern = '^git-lfs-windows-amd64-v[\d.]+\.zip$'
        $label = 'Git LFS'
    }
    Confirm-Download "$label from GitHub into .mc"
    $release = Invoke-RestMethod "https://api.github.com/repos/$repo/releases/latest"
    $asset = $release.assets | Where-Object { $_.name -match $pattern } | Select-Object -First 1
    if (!$asset -or $asset.digest -notmatch '^sha256:[a-f0-9]{64}$' -or
        !$asset.browser_download_url.StartsWith("https://github.com/$repo/releases/download/")) {
        throw "Cannot verify the $label package."
    }
    Write-Host "Installing $label..."
    $file = Join-Path $local $asset.name
    Download $asset.browser_download_url $file $asset.digest.Substring(7)
    $temp = "$local\$tool-$([guid]::NewGuid())"
    if ($tool -eq 'git') {
        $p = Start-Process $file -ArgumentList @('-y',('-o"' + $temp + '"')) -WindowStyle Hidden -PassThru
        Wait-Install $p 'Extracting Git'
        if ($p.ExitCode -or !(Test-Path -LiteralPath "$temp\cmd\git.exe")) { throw 'Git extraction failed.' }
    } else {
        Folder $temp
        & tar.exe -xf $file --strip-components 1 -C $temp
        if ($LASTEXITCODE -or !(Test-Path -LiteralPath "$temp\git-lfs.exe")) { throw 'Git LFS extraction failed.' }
    }
    Move-Item -LiteralPath $temp -Destination "$local\$tool"
    Remove-Item -LiteralPath $file
}

function Check-Git {
    if (!(Get-Command git.exe -ErrorAction SilentlyContinue)) {
        Install-GitTool 'git'
        $env:Path = "$local\git\cmd;$env:Path"
    }
    $script:hasManager = $false
    try {
        & git.exe credential-manager --version 2>$null | Out-Null
        $script:hasManager = $LASTEXITCODE -eq 0
    } catch {}
    if ($script:hasManager -and !$script:gitOptions.Count) {
        $helper = & git.exe config --get-urlmatch credential.helper https://github.com
        if (!$helper -or $helper -eq 'helper-selector') { Use-GitManager }
    }
    $found = $false
    try {
        $version = & git.exe lfs version 2>$null
        $found = $LASTEXITCODE -eq 0 -and $version -match '^git-lfs/'
    } catch {}
    if (!$found) {
        Install-GitTool 'lfs'
        $env:Path = "$local\lfs;$env:Path"
        Git-Run lfs version | Out-Null
    }
}

function Repo-URL {
    $saved = ''
    Write-Host 'Every shared world needs a GitHub repository. Each world uses its own branch.'
    if (Test-Path -LiteralPath "$local\repository.txt") {
        $saved = Get-Content -LiteralPath "$local\repository.txt" -First 1
    }
    $url = Ask 'GitHub repository URL' $saved
    if ($url -notmatch '^https://github\.com/[a-z0-9-]+/[a-z0-9._-]+/?$') {
        throw 'Paste the HTTPS URL of your group repository.'
    }
    return $url.TrimEnd('/')
}

function Remember-Repo($url) {
    Set-Content -LiteralPath "$local\repository.txt" -Value $url -Encoding UTF8
}

function Server-Branch($branch) {
    return ($branch -cmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$' -and $branch -notin @('HEAD','hosting','RLCraft-legacy'))
}

function List-Branches($url) {
    $rows = Git-Run ls-remote --heads $url
    foreach ($row in $rows) {
        if ($row -match '\srefs/heads/(.+)$') { $Matches[1] }
    }
}

function Join-Server {
    Check-Git
    $url = Repo-URL
    Confirm-Download 'the list of server branches'
    $refs = @(List-Branches $url)
    $choices = @($refs | Where-Object { Server-Branch $_ })
    if (!$choices.Count) { throw 'No servers found. Use S on the PC with the first server.' }
    Remember-Repo $url
    Write-Host ''
    Write-Host '  Shared servers'
    for ($i=0; $i -lt $choices.Count; $i++) {
        $branch = $choices[$i]
        $busy = if ($refs -ccontains "hosting/$branch") { '  (busy)' } else { '' }
        Write-Host "  $($i+1)  $branch$busy"
    }
    $n = Ask 'Server number'
    if (!$n) { return }
    if ($n -notmatch '^\d+$' -or [int]$n -lt 1 -or [int]$n -gt $choices.Count) { throw 'Choose a listed number.' }
    $branch = $choices[[int]$n-1]
    if ($refs -ccontains "hosting/$branch") { throw 'This server is busy. Wait for the upload to finish.' }
    foreach ($folder in Get-ChildItem -LiteralPath $servers -Directory) {
        if (!(Test-Path -LiteralPath "$($folder.FullName)\.git")) { continue }
        if ((Git-Run -C $folder.FullName remote get-url origin) -eq $url -and
            (Git-Run -C $folder.FullName branch --show-current) -ceq $branch) {
            Set-Content -LiteralPath $selected -Value $folder.Name -Encoding UTF8
            Write-Host "Already downloaded. Selected $($folder.Name)."
            return
        }
    }
    $name = Ask 'Local folder' $branch
    Select-Name $name
    Confirm-Download "the server, mods and save from branch $branch"
    $dir = "$servers\$name"
    $temp = "$local\join-$([guid]::NewGuid())"
    Write-Host "Downloading $branch..."
    Git-Run clone --progress --no-checkout -c core.longpaths=true -c core.autocrlf=false --branch $branch --single-branch $url $temp
    Push-Location -LiteralPath $temp
    try {
        if (!(Git-Run ls-tree --name-only HEAD -- .mcserver.json)) { throw 'This branch does not contain an MC Server Share server.' }
        Git-Run lfs install --local | Out-Null
        Git-Run checkout -q $branch
        Git-Run lfs pull
        $info = Read-Json .mcserver.json
        Forge-File $info.minecraft $info.forge | Out-Null
    } finally { Pop-Location }
    [IO.Directory]::Move($temp,$dir)
    Set-Location -LiteralPath $dir
    $name | Set-Content -LiteralPath $selected -Encoding UTF8
    Install-Forge $info
}

function Check-Files {
    if (Test-Path server.properties) {
        if (Select-String -Path server.properties -Pattern '^\s*rcon\.password\s*=\s*\S' -Quiet) {
            throw 'Remove the RCON password from server.properties before uploading.'
        }
        if (Select-String -Path server.properties -Pattern '^\s*management-server-enabled\s*[:=\s]\s*true|^\s*management-server-tls-keystore-password\s*[:=\s]\s*\S' -Quiet) {
            throw 'Disable the management API and remove its keystore password before sharing.'
        }
        if (Select-String -Path server.properties -Pattern '^level-name=(?!world\s*$)' -Quiet) {
            throw 'Shared servers use the world folder. Check level-name in server.properties.'
        }
    }
}

function Clear-ManagementSecret {
    if (!(Test-Path server.properties)) { return }
    # Preserve the original bytes and line endings of the other Java properties.
    $file = (Resolve-Path server.properties).Path
    $encoding = [Text.Encoding]::GetEncoding(28591)
    $raw = [IO.File]::ReadAllText($file, $encoding)
    $clean = $raw -creplace '(?m)^([ \t]*management-server-secret[ \t]*=)[^\r\n]*','$1'
    if ($clean -match '(?m)^[ \t]*management-server-secret[ \t]*(?:[:=][ \t]*\S|[ \t]+[^ \t:=\r\n])') {
        throw 'Clear management-server-secret in server.properties before sharing.'
    }
    if ($raw -ceq $clean) { return }
    $tmp = Join-Path (Split-Path $file) ".git\properties-$([guid]::NewGuid()).tmp"
    [IO.File]::WriteAllText($tmp, $clean, $encoding)
    [IO.File]::Replace($tmp, $file, [System.Management.Automation.Language.NullString]::Value)
}

function Commit-Save {
    Check-Files
    Clear-ManagementSecret
    Git-Run add -A -- .
    if (Git-Run diff --cached --name-only) {
        Git-Run commit -q -m "Update from $env:GIT_AUTHOR_NAME"
    }
}

function Share-Server {
    Check-Git
    $pending = Test-Path .git/initial-share
    if ((Test-Path .git) -and !$pending) { throw 'Already connected.' }
    $branch = if ($pending) { Git-Run branch --show-current } else { (Get-Item .).Name }
    if (!(Server-Branch $branch)) { throw 'Use a short server name without spaces. HEAD and hosting are reserved.' }
    $url = if ($pending) { Git-Run remote get-url origin } else { Repo-URL }
    Check-Files
    Write-Host "New branch: $branch"
    if (!(Test-Path world/level.dat)) { Write-Host 'No save yet. The first start will generate the world.' }
    if (!(Approve "Check branches and upload $($branch)?")) { return }
    $refs = @(List-Branches $url)
    if ($refs -contains $branch) {
        if ($pending -and $refs -ccontains $branch -and (Remote-Id "refs/heads/$branch") -eq (Git-Run rev-parse HEAD)) {
            Remove-Item .git/initial-share
            Remember-Repo $url
            Write-Host 'Upload already complete.'
            return
        }
        throw "Branch $branch already exists. Use J to download it or choose another server name."
    }
    if ($refs -contains "hosting/$branch" -or $refs -contains 'hosting') { throw 'The branch is reserved. Check the hosting locks.' }
    if (!$pending) {
        Git-Run init -q -b $branch
        Git-Run config core.longpaths true
        Git-Run config core.autocrlf false
        Git-Run remote add -t $branch origin $url
        Set-Content .git/initial-share 'pending'
    }
    Git-Run lfs install --local | Out-Null
    @'
/*
!/.gitignore
!/.gitattributes
!/.mcserver.json
!/world/
!/mods/
!/config/
!/defaultconfigs/
!/kubejs/
!/scripts/
!/server.properties
!/whitelist.json
!/ops.json
!/banned-ips.json
!/banned-players.json
**/session.lock
**/.env*
**/*.log
'@ | Set-Content .gitignore -Encoding ASCII
    Git-Run lfs track 'mods/*.jar' | Out-Null
    Commit-Save
    Write-Host "Uploading $branch..."
    Git-Run push --progress -u "--force-with-lease=refs/heads/$($branch):" origin "HEAD:refs/heads/$branch"
    Remember-Repo $url
    Remove-Item .git/initial-share
    Write-Host "Shared $branch on $url"
}

function Remote-Id($ref) {
    $line = Git-Run ls-remote --refs origin $ref
    if ($line) { return ($line -split '\s+')[0] }
}

function Release-Lock($s) {
    $lock = "refs/heads/hosting/$($s.branch)"
    Git-Run push -q "--force-with-lease=$($lock):$($s.id)" origin ":$lock"
    Remove-Item .git/session.json
}

function Upload($s) {
    # Earlier sessions always used main.
    if (!$s.PSObject.Properties['branch']) { $s | Add-Member NoteProperty branch 'main' }
    $branch = $s.branch
    if (!(Server-Branch $branch) -or (Git-Run remote get-url origin) -cne $s.origin -or
        (Git-Run remote get-url --push origin) -cne $s.origin -or (Git-Run branch --show-current) -cne $branch) {
        throw 'Repository or branch changed. Check the settings before retrying.'
    }
    $ref = "refs/heads/$branch"
    $lock = "refs/heads/hosting/$branch"
    $owner = Remote-Id $lock
    $remote = Remote-Id $ref
    if ($owner -ne $s.id) {
        if ($s.phase -eq 'claim' -or ($s.phase -eq 'upload' -and $s.tip -eq $remote)) {
            Remove-Item .git/session.json
            Write-Host 'No outstanding upload.'
            return
        }
        throw 'Lock ownership changed. Your save is still on this PC.'
    }
    if ($s.phase -eq 'claim') { Release-Lock $s; return }
    if ($remote -ne $s.base) { throw 'Remote save changed. Keep both copies for recovery.' }
    Write-Host "Uploading $branch..."
    Commit-Save
    $s.tip = Git-Run rev-parse HEAD
    $s.phase = 'upload'
    Save-Json '.git/session.json' $s
    Git-Run push --progress --atomic "--force-with-lease=$($lock):$($s.id)" origin "HEAD:$ref" ":$lock"
    Remove-Item .git/session.json
    Complete
}

function Claim {
    if (Test-Path .git/initial-share) { throw 'Finish sharing this server first.' }
    $branch = Git-Run branch --show-current
    if (!(Server-Branch $branch)) { throw 'Check the server branch.' }
    $ref = "refs/heads/$branch"
    $lock = "refs/heads/hosting/$branch"
    $url = Git-Run remote get-url origin
    if ((Git-Run remote get-url --push origin) -cne $url) { throw 'Use one repository for download and upload.' }
    Confirm-Download "$branch from $url and upload on stop"
    if (Remote-Id $lock) { throw 'Already hosted or waiting for an upload.' }
    $tree = Git-Run rev-parse 'HEAD^{tree}'
    $id = Git-Run commit-tree $tree -p HEAD -m "Hosting $branch $([guid]::NewGuid())"
    $s = [pscustomobject]@{id=$id;origin=$url;branch=$branch;phase='claim';base='';tip=''}
    Save-Json '.git/session.json' $s
    try {
        Git-Run push -q "--force-with-lease=$($lock):" origin "$($id):$lock" | Out-Host
        Write-Host "Syncing $branch..."
        Git-Run fetch --progress --no-tags origin "$($ref):refs/remotes/origin/$branch"
        $s.base = Git-Run rev-parse "refs/remotes/origin/$branch"
        if ((Git-Run rev-parse HEAD) -ne $s.base) {
            if (Git-Run status --porcelain) { throw 'Local edits and a newer shared save. Back up edits and move them aside first.' }
            Git-Run merge --ff-only --quiet $s.base
            if ((Git-Run rev-parse HEAD) -ne $s.base) { throw 'Unpublished local commits. Check your server folder.' }
        }
        Git-Run lfs pull | Out-Host
        return $s
    } catch {
        if ((Remote-Id $lock) -eq $s.id) { Release-Lock $s }
        else { Remove-Item .git/session.json }
        throw
    }
}

function Complete {
    Write-Host 'COMPLETE'
    Dolphin
}

function Dolphin {
    Write-Host @'
                   YAao,
                    Y8888b,
                  ,oA8888888b,
            ,aaad8888888888888888bo,
         ,d888888888888888888888888888b,
       ,888888888888888888888888888888888b,
      d8888888888888888888888888888888888888,
     d888888888888888888888888888888888888888b
    d888888P'                    `Y888888888888,
    88888P'                    Ybaaaa8888888888l
   a8888'                      `Y8888P' `V888888
 d8888888a                                `Y8888
AY/'' `\Y8b                                 ``Y8b
Y'      `YP                                    ~~
         `'
'@
}

function Show-Address {
    $port = 25565
    if (Test-Path server.properties) {
        $line = Select-String -Path server.properties -Pattern '^server-port=(\d+)' | Select-Object -First 1
        if ($line) { $port = $line.Matches[0].Groups[1].Value }
    }
    Write-Host "You       localhost:$port" -ForegroundColor Yellow
    $ip = Tail-IP
    if ($ip) { Write-Host "Friends   $($ip):$port  (Tailscale)" -ForegroundColor Yellow }
    $warning = "To end the server, type stop and press Enter.`nDo not close this tab until you see COMPLETE."
    if ($Host.UI.SupportsVirtualTerminal) {
        $esc = [char]27
        Write-Host "$esc[38;2;255;150;40m$warning$esc[0m"
    } else {
        Write-Host $warning -ForegroundColor DarkYellow
    }
}

function Show-Startup {
    Write-Host ''
    Show-Address
    Write-Host ''
    Start-Sleep -Seconds 2
}

function Check-Eula {
    if ((Test-Path eula.txt) -and (Select-String -Path eula.txt -Pattern '^eula=true\s*$' -Quiet)) { return }
    Write-Host 'https://www.minecraft.net/eula'
    if ((Ask 'Agree to the Minecraft EULA? Type YES') -cne 'YES') { throw 'Server not started.' }
    Set-Content eula.txt 'eula=true' -Encoding ascii
}

function Start-Game {
    if (Test-Path '.git/session.json') { throw 'Use Retry after the server stops.' }
    Check-Eula
    $s = $null
    if (Test-Path .git) { Check-Git; $s = Claim }
    try {
        $info = Read-Json .mcserver.json
        Install-Forge $info
        $java = Get-Java $info.minecraft
        $file = Forge-File $info.minecraft $info.forge
        $options = @('-Xms1G','-Xmx6G')
        if ($file.EndsWith('.jar')) { $options += @('-jar',$file) }
        else { $options += "@$file" }
        $options += 'nogui'
        if ($s) { Check-Files; Clear-ManagementSecret }
        if (Test-Path 'mods') {
            foreach ($jar in Get-ChildItem -Path 'mods' -File -Filter '*.jar') {
                if ($jar.Length -lt 1024 -and (Select-String -LiteralPath $jar.FullName -SimpleMatch 'git-lfs.github.com/spec' -Quiet)) {
                    throw 'Missing mod data. Run git lfs pull in the server folder.'
                }
            }
        }
        Show-Startup
        if ($s) {
            $s.phase = 'playing'
            Save-Json '.git/session.json' $s
        }
        $started = (Get-Date).AddSeconds(-1)
        # Forge needs a real Windows console for JLine. Watch the log without piping Java's output.
        $launch = [Diagnostics.ProcessStartInfo]::new($java, ($options -join ' '))
        $launch.WorkingDirectory = (Get-Location).Path
        $launch.UseShellExecute = $false
        $server = [Diagnostics.Process]::Start($launch)
        while (!$server.WaitForExit(500)) {
            try {
                $log = Get-Item -LiteralPath 'logs/latest.log' -ErrorAction Stop
                if ($log.LastWriteTime -ge $started -and
                    (Get-Content -LiteralPath $log.FullName -Tail 80 -ErrorAction Stop) -match 'Done \(') {
                    Write-Host ''
                    Show-Address
                    break
                }
            } catch { continue }
        }
        $server.WaitForExit()
        if ($server.ExitCode -ne 0 -or !(Test-Path logs/latest.log) -or
            (Get-Item logs/latest.log).LastWriteTime -lt $started -or
            !(Select-String -Path logs/latest.log -Pattern 'Done \(' -Quiet) -or
            !(Select-String -Path logs/latest.log -Pattern 'Stopping server' -Quiet)) {
            throw 'Server did not shut down normally. Check logs/latest.log before retrying.'
        }
        if ($s) { Upload $s } else { Complete }
    } catch {
        if ($s -and $s.phase -eq 'claim') { Release-Lock $s }
        throw
    }
}

function Legacy-Game($action) {
    $cfg = Read-Json "$legacy\.git\mc-settings.json"
    if ($cfg.tunnel) { throw 'Disable the old ngrok option first.' }
    Check-Git
    if ($action -eq 'Start') { Confirm-Download 'the public RLCraft save and mods and upload on stop' }
    $env:MC_JAVA = Get-Java '1.12.2'
    $env:MC_RAM = '6G'
    $env:MCS_NO_PAUSE = '1'
    if ($action -eq 'Start') {
        Show-Startup
        & '.\start.bat'
    } else {
        & '.\retry-upload.bat'
    }
    if ($LASTEXITCODE -eq 0) { Dolphin }
}

function Main {
    Folder $local
    Folder $servers
    $env:GIT_AUTHOR_NAME = $env:GIT_COMMITTER_NAME = 'MC Server Share'
    $env:GIT_AUTHOR_EMAIL = $env:GIT_COMMITTER_EMAIL = 'host@mc-share.invalid'
    $name = ''
    if (Test-Path -LiteralPath $selected) { $name = Get-Content -LiteralPath $selected -First 1 }
    while ($true) {
        Set-Location -LiteralPath $root
        $list = @()
        if (Test-Path -LiteralPath "$legacy\.git\mc-settings.json") { $list += 'RLCraft-legacy' }
        $list += @(Get-ChildItem -LiteralPath $servers -Directory | Where-Object { Test-Path -LiteralPath "$($_.FullName)\.mcserver.json" } | ForEach-Object { $_.Name })
        if ($name -notin $list) { $name = $list | Select-Object -First 1 }
        $old = $name -eq 'RLCraft-legacy'
        $retry = $false
        Write-Host ''
        Write-Host '  MC Server Share' -ForegroundColor Cyan
        if ($name) {
            $repo = ''
            if ($old) {
                Set-Location -LiteralPath "$legacy\server1.20.4"
                $info = @{minecraft='1.12.2'; forge='14.23.5.2860'}
                $folder = 'Server\server1.20.4'
                $repo = 'franklin-yuan/mc-server-share (public)'
                $branch = 'RLCraft'
                $retry = Test-Path "$legacy\.git\mc-session.json"
            } else {
                $folder = "Servers\$name"
                Set-Location -LiteralPath "$root\$folder"
                $info = Read-Json .mcserver.json
                if ((Test-Path .git/HEAD) -and !(Test-Path .git/initial-share)) {
                    $branch = (Get-Content .git/HEAD -First 1) -replace '^ref: refs/heads/',''
                    $repo = 'GitHub'
                    if ((Get-Content .git/config -Raw) -match '(?m)^\[remote "origin"\]\s+url\s*=\s*https://github\.com/([a-z0-9-]+/[a-z0-9_.-]+)/?\s*$') {
                        $repo = $Matches[1] -replace '\.git$',''
                    }
                }
                $retry = Test-Path '.git/session.json'
            }
            Write-Host ''
            Write-Host "  Loaded Server   $name"
            Write-Host "  Minecraft       $($info.minecraft)"
            Write-Host "  Forge           $($info.forge)"
            Write-Host "  Local folder    $folder"
            if ($repo) {
                Write-Host "  GitHub repo     $repo"
                Write-Host "  Branch          $branch"
            } else { Write-Host '  Storage         This PC only' }
            Write-Host ''
            if ($retry) { Write-Host '  R  Retry upload after shutdown' }
            else { Write-Host '  Press Enter to host the loaded server' }
            Write-Host '  W  Switch world     M  Mods folder'
            if (!$old -and (!(Test-Path .git) -or (Test-Path .git/initial-share))) { Write-Host '  S  Share on GitHub' }
        }
        Write-Host ''
        Write-Host '  N  New server       J  Get shared server'
        Write-Host '  T  Tailscale        H  Help'
        Write-Host '  G  GitHub sign-in   Q  Quit'
        Write-Host ''
        $choice = Ask '>'
        Write-Host ''
        try {
            switch ($choice) {
                'Q' { return }
                'G' { Connect-GitHub }
                'H' {
                    Write-Host '  N  Create a Forge server on this PC. Add your own mods with M.'
                    Write-Host '  S  Upload a local world to a new branch in your group GitHub repository.'
                    Write-Host '  J  Download a world from your group repository so you can host it.'
                    Write-Host '     To play while a friend hosts, use Multiplayer in Minecraft.'
                    Write-Host '  W  Select a server already on this PC.'
                    Write-Host '  M  Open the selected server mods folder.'
                    Write-Host '  T  Set up Tailscale to play over the internet.'
                    Write-Host '  Enter  Host the loaded server. Only one person can host each shared world.'
                    Write-Host '     Type stop in the server console and wait for COMPLETE before closing.'
                    Write-Host '  R  Retry a failed upload so the next person can host.'
                    Write-Host '  G  Sign in through your browser or switch GitHub accounts for this session.'
                    Write-Host '  Q  Close the launcher.'
                    [void](Ask 'Press Enter to return')
                }
                'T' { Setup-Network }
                'N' { New-Server }
                'J' { Join-Server }
                'W' {
                    for ($i=0; $i -lt $list.Count; $i++) { Write-Host "  $($i+1)  $($list[$i])" }
                    $n = Ask 'World number'
                    if ($n -match '^\d+$' -and [int]$n -ge 1 -and [int]$n -le $list.Count) {
                        $list[[int]$n-1] | Set-Content -LiteralPath $selected -Encoding UTF8
                    }
                }
                'M' {
                    if ($name) {
                        Write-Host 'Forge does not install a modpack. Copy your server mod .jar files into this folder.'
                        Write-Host 'Use mods for this Minecraft and Forge version. Leave client-only mods out of this folder.'
                        Write-Host 'Return to the launcher after copying the files, then start the server.'
                        if ((Ask 'Enter to open the mods folder, Q to cancel') -eq 'Q') { break }
                        Folder 'mods'
                        & explorer.exe (Resolve-Path mods).Path
                    }
                }
                'S' { if ($name -and !$old) { Share-Server } }
                'R' {
                    if (!$retry) { break }
                    if ($old) { Write-Host 'This uploads your save to the public RLCraft branch.'; Legacy-Game 'Retry' }
                    elseif ((Ask 'Server stopped and save checked? Type YES') -ceq 'YES') {
                        Check-Git
                        Upload (Read-Json '.git/session.json')
                    }
                }
                '' {
                    if (!$name -or $retry) { break }
                    if ($old) { Legacy-Game 'Start' } else { Start-Game }
                }
            }
        } catch [OperationCanceledException] {
            Write-Host 'Cancelled.'
        } catch {
            Write-Host "Error: $_" -ForegroundColor Red
        }
        if (Test-Path -LiteralPath $selected) { $name = Get-Content -LiteralPath $selected -First 1 }
    }
}

try {
    Folder $local
    $guard = [IO.File]::Open("$local\launcher.lock",'OpenOrCreate','ReadWrite','None')
    Main
} finally {
    if ($guard) { $guard.Dispose() }
}
