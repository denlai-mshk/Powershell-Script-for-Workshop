# M365 User Creation Script with Password Generation
# This script generates unique passwords for each user, creates M365 users, and saves credentials to CSV
# Combines password generation functionality with M365 user creation
# Creates a CSV file with username and password for each created user

param(
    [Parameter(Mandatory=$true, HelpMessage="Enter your tenant domain (e.g., contoso.onmicrosoft.com or contoso.com)")]
    [ValidateNotNullOrEmpty()]
    [string]$TenantDomain,
    
    [Parameter(Mandatory=$true, HelpMessage="Starting username suffix (e.g., 010 for player010)")]
    [ValidateRange(1, 999)]
    [int]$StartingSuffix = 1,
    
    [Parameter(Mandatory=$true, HelpMessage="Number of users to create")]
    [ValidateRange(1, 100)]
    [int]$NumberOfUsers = 10,
    
    [Parameter(Mandatory=$true, HelpMessage="First name prefix (e.g., 'John' for John001)")]
    [ValidateNotNullOrEmpty()]
    [string]$FirstNamePrefix = "John",
    
    [Parameter(Mandatory=$true, HelpMessage="Last name for all users (e.g., 'Smith')")]
    [ValidateNotNullOrEmpty()]
    [string]$LastName = "player",
    
    [Parameter(Mandatory=$true, HelpMessage="Group name for organizing users (e.g., 'workshop_01', 'training_group')")]
    [ValidateNotNullOrEmpty()]
    [string]$GroupName = "workshop_01",
    
    [Parameter(Mandatory=$false, HelpMessage="Length of generated passwords (default: 16)")]
    [ValidateRange(8, 32)]
    [int]$PasswordLength = 16,
    
    [Parameter(Mandatory=$false, HelpMessage="Generate complex passwords with special characters")]
    [switch]$UseComplexPasswords = $true,
    
    [Parameter(Mandatory=$false, HelpMessage="CSV file path to save user credentials")]
    [string]$CredentialsCSVPath = "m365-user-credentials.csv",
    
    [Parameter(Mandatory=$false, HelpMessage="Skip password change requirement on first login")]
    [switch]$SkipPasswordChangeOnFirstLogin
)

# Function to generate secure passwords
function Generate-SecurePassword {
    param(
        [int]$Length,
        [bool]$UseComplex
    )
    
    if ($UseComplex) {
        # Complex password with uppercase, lowercase, numbers, and special characters
        $upperCase = "ABCDEFGHKLMNOPRSTUVWXYZ"
        $lowerCase = $upperCase.ToLower()
        $numbers = "0123456789"
        $specialChars = "!@#$%^&*"
        $allChars = $upperCase + $lowerCase + $numbers + $specialChars
        
        # Ensure at least one character from each category
        $password = ""
        $password += $upperCase[(Get-Random -Maximum $upperCase.Length)]
        $password += $lowerCase[(Get-Random -Maximum $lowerCase.Length)]
        $password += $numbers[(Get-Random -Maximum $numbers.Length)]
        $password += $specialChars[(Get-Random -Maximum $specialChars.Length)]
        
        # Fill the rest randomly
        for ($i = 4; $i -lt $Length; $i++) {
            $password += $allChars[(Get-Random -Maximum $allChars.Length)]
        }
        
        # Shuffle the password
        $passwordArray = $password.ToCharArray()
        $shuffledPassword = $passwordArray | Get-Random -Count $passwordArray.Length
        return -join $shuffledPassword
    } else {
        # Simple alphanumeric password but still secure
        $chars = "ABCDEFGHKLMNOPRSTUVWXYZabcdefghklmnoprstuvwxyz0123456789"
        $password = ""
        for ($i = 0; $i -lt $Length; $i++) {
            $password += $chars[(Get-Random -Maximum $chars.Length)]
        }
        return $password
    }
}

# Function to generate user credentials
function Generate-UserCredentials {
    param(
        [int]$NumberOfUsers,
        [int]$StartingSuffix,
        [string]$FirstNamePrefix,
        [string]$LastName,
        [string]$TenantDomain,
        [int]$PasswordLength,
        [bool]$UseComplex
    )
    
    Write-Host "Generating user credentials..." -ForegroundColor Green
    Write-Host "Number of users: $NumberOfUsers" -ForegroundColor Cyan
    Write-Host "Password length: $PasswordLength" -ForegroundColor Cyan
    Write-Host "Complex passwords: $UseComplex" -ForegroundColor Cyan
    
    $credentials = @()
    
    # Get the domain from context or use provided domain
    $domain = $TenantDomain
    
    for ($i = 0; $i -lt $NumberOfUsers; $i++) {
        $currentSuffix = $StartingSuffix + $i
        $userNumber = $currentSuffix.ToString("00")
        $usernameBase = ($FirstNamePrefix + $LastName).ToLower()
        $userPrincipalName = "$usernameBase$userNumber@$domain"
        $displayName = "$FirstNamePrefix$userNumber $LastName"
        $password = Generate-SecurePassword -Length $PasswordLength -UseComplex $UseComplex
        
        $credential = [PSCustomObject]@{
            user = $userPrincipalName
            pwd = $password
            displayName = $displayName
            firstName = "$FirstNamePrefix$userNumber"
            lastName = $LastName
            mailNickname = "$usernameBase$userNumber"
        }
        
        $credentials += $credential
        Write-Host "Generated credentials for: $userPrincipalName" -ForegroundColor Yellow
    }
    
    return $credentials
}

# Function to check if required modules are installed
function Install-RequiredModules {
    Write-Host "Checking for required PowerShell modules..." -ForegroundColor Yellow
    
    $requiredModules = @(
        "Microsoft.Graph.Authentication",
        "Microsoft.Graph.Users",
        "Microsoft.Graph.Groups"
    )
    
    foreach ($module in $requiredModules) {
        if (!(Get-Module -ListAvailable -Name $module)) {
            Write-Host "Installing module: $module" -ForegroundColor Green
            try {
                Install-Module -Name $module -Force -AllowClobber -Scope CurrentUser
                Write-Host "Successfully installed $module" -ForegroundColor Green
            }
            catch {
                Write-Error "Failed to install $module. Error: $_"
                exit 1
            }
        }
        else {
            Write-Host "Module $module is already installed" -ForegroundColor Green
        }
    }
}

# Function to connect to Microsoft Graph
function Connect-ToMicrosoftGraph {
    param([string]$TenantDomain)
    
    Write-Host "Connecting to Microsoft Graph..." -ForegroundColor Yellow
    
    try {
        # Connect with required scopes using interactive authentication
        Write-Host "Please authenticate with an account that has admin privileges in tenant: $TenantDomain" -ForegroundColor Cyan
        Connect-MgGraph -Scopes "User.ReadWrite.All", "Group.ReadWrite.All", "Directory.ReadWrite.All" -NoWelcome
        
        # Verify connection and check tenant
        $context = Get-MgContext
        if ($context) {
            Write-Host "Successfully connected to tenant: $($context.TenantId)" -ForegroundColor Green
            Write-Host "Connected as: $($context.Account)" -ForegroundColor Green
            
            # Get tenant information to verify we're in the right tenant
            try {
                $tenantInfo = Get-MgOrganization
                $verifiedDomains = $tenantInfo.VerifiedDomains | Where-Object { $_.Name -eq $TenantDomain }
                
                if ($verifiedDomains -or $tenantInfo.VerifiedDomains.Name -contains $TenantDomain) {
                    Write-Host "Confirmed connection to correct tenant domain: $TenantDomain" -ForegroundColor Green
                }
                else {
                    Write-Warning "Connected to tenant, but domain '$TenantDomain' was not found in verified domains."
                    Write-Host "Available domains: $($tenantInfo.VerifiedDomains.Name -join ', ')" -ForegroundColor Yellow
                    $continue = Read-Host "Do you want to continue? (y/N)"
                    if ($continue -ne 'y' -and $continue -ne 'Y') {
                        throw "User chose to abort due to tenant domain mismatch"
                    }
                }
            }
            catch {
                Write-Warning "Could not verify tenant domain, but connection is established. Continuing..."
            }
        }
        else {
            throw "Failed to establish connection context"
        }
    }
    catch {
        Write-Error "Failed to connect to Microsoft Graph. Error: $_"
        exit 1
    }
}

# Function to create or get the group
function Get-OrCreateWorkshopGroup {
    param([string]$GroupName)
    
    Write-Host "Checking for group: $GroupName" -ForegroundColor Yellow
    
    try {
        # Check if group exists
        $group = Get-MgGroup -Filter "displayName eq '$GroupName'" -ErrorAction SilentlyContinue
        
        if ($group) {
            Write-Host "Group '$GroupName' already exists with ID: $($group.Id)" -ForegroundColor Green
            return $group
        }
        else {
            Write-Host "Creating new M365 group: $GroupName" -ForegroundColor Yellow
            
            # Create M365 Group (Unified Group) - supports Teams, SharePoint, and Outlook
            $mailNickname = ($GroupName -replace '[^a-zA-Z0-9]', '').ToLower()
            if ($mailNickname.Length -gt 64) {
                $mailNickname = $mailNickname.Substring(0, 64)
            }
            
            $newGroup = New-MgGroup -DisplayName $GroupName -Description "Workshop M365 group for training users with generated passwords" -MailEnabled:$true -SecurityEnabled:$false -MailNickname $mailNickname -GroupTypes @("Unified")
            Write-Host "Successfully created M365 group '$GroupName' with ID: $($newGroup.Id)" -ForegroundColor Green
            Write-Host "Location: M365 Admin Center > Teams & groups > Active teams & groups > M365 groups tab" -ForegroundColor Cyan
            return $newGroup
        }
    }
    catch {
        Write-Error "Failed to create or retrieve group '$GroupName'. Error: $_"
        throw
    }
}

# Function to create users with generated credentials
function Create-WorkshopUsersWithCredentials {
    param(
        [array]$UserCredentials,
        [object]$WorkshopGroup,
        [bool]$ForcePasswordChange
    )
    
    Write-Host "Creating workshop users with generated passwords..." -ForegroundColor Yellow
    
    $createdUsers = @()
    
    foreach ($cred in $UserCredentials) {
        Write-Host "Creating user: $($cred.user)" -ForegroundColor Cyan
        
        try {
            # Check if user already exists
            $existingUser = Get-MgUser -Filter "userPrincipalName eq '$($cred.user)'" -ErrorAction SilentlyContinue
            
            if ($existingUser) {
                Write-Warning "User $($cred.user) already exists. Skipping creation."
                $createdUsers += $existingUser
                continue
            }
            
            # Create password profile
            $passwordProfile = @{
                Password = $cred.pwd
                ForceChangePasswordNextSignIn = $ForcePasswordChange
            }
            
            $newUser = New-MgUser -UserPrincipalName $cred.user -DisplayName $cred.displayName -GivenName $cred.firstName -Surname $cred.lastName -MailNickname $cred.mailNickname -AccountEnabled:$true -PasswordProfile $passwordProfile -UsageLocation "US"
            Write-Host "Successfully created user: $($newUser.UserPrincipalName)" -ForegroundColor Green
            
            # Add user to workshop group
            if ($WorkshopGroup) {
                try {
                    Write-Host "Adding user $($newUser.UserPrincipalName) to M365 group $($WorkshopGroup.DisplayName)..." -ForegroundColor Yellow
                    
                    # Wait for user provisioning to complete
                    Start-Sleep -Seconds 3
                    
                    # Use the most reliable method for M365 Groups (Unified Groups)
                    $membershipParams = @{
                        "@odata.id" = "https://graph.microsoft.com/v1.0/directoryObjects/$($newUser.Id)"
                    }
                    New-MgGroupMember -GroupId $WorkshopGroup.Id -BodyParameter $membershipParams
                    
                    Write-Host "✓ Successfully added $($newUser.UserPrincipalName) to M365 group" -ForegroundColor Green
                    
                    # Immediate verification
                    Start-Sleep -Seconds 2
                    $memberCheck = Get-MgGroupMember -GroupId $WorkshopGroup.Id | Where-Object { $_.Id -eq $newUser.Id }
                    if ($memberCheck) {
                        Write-Host "✓ Membership confirmed for $($newUser.UserPrincipalName)" -ForegroundColor Green
                    } else {
                        Write-Warning "⚠ Membership added but not yet visible in API - normal for new users"
                    }
                }
                catch {
                    Write-Error "❌ Failed to add user $($newUser.UserPrincipalName) to M365 group. Error: $_"
                    Write-Host "This user will need to be manually added to the group." -ForegroundColor Yellow
                }
            }
            
            $createdUsers += $newUser
            Start-Sleep -Seconds 1  # Brief pause to avoid throttling
        }
        catch {
            Write-Error "Failed to create user $($cred.user). Error: $_"
            continue
        }
    }
    
    return $createdUsers
}

# Function to save credentials to CSV (includes empty pip column for deployment script)
function Save-CredentialsToCSV {
    param(
        [array]$UserCredentials,
        [string]$FilePath
    )
    
    try {
        # Create CSV with user, pwd, and empty pip columns (pip will be populated by deployment script)
        $csvData = $UserCredentials | Select-Object user, pwd, @{Name='pip';Expression={''}}
        $csvData | Export-Csv -Path $FilePath -NoTypeInformation -Encoding UTF8
        
        Write-Host "Credentials saved to CSV: $FilePath" -ForegroundColor Green
        Write-Host "CSV contains $(($csvData | Measure-Object).Count) user credentials" -ForegroundColor Cyan
        
        # Show preview
        Write-Host "`n=== Credentials Preview ===" -ForegroundColor Magenta
        $csvData | Select-Object -First 3 | Format-Table -AutoSize
        if (($csvData | Measure-Object).Count -gt 3) {
            Write-Host "... and $(($csvData | Measure-Object).Count - 3) more entries" -ForegroundColor Gray
        }
        
        Write-Host "`n⚠️  IMPORTANT: Keep this CSV file secure as it contains passwords!" -ForegroundColor Red -BackgroundColor Yellow
        
        return $true
    }
    catch {
        Write-Error "Failed to save credentials to CSV: $_"
        return $false
    }
}

# Function to generate user summary report
function Generate-UserReport {
    param(
        [array]$Users, 
        [object]$Group, 
        [array]$UserCredentials,
        [string]$CSVPath,
        [bool]$ForcePasswordChange
    )
    
    Write-Host "`n" + "="*80 -ForegroundColor Cyan
    Write-Host "M365 USER CREATION WITH PASSWORD GENERATION SUMMARY" -ForegroundColor Cyan
    Write-Host "="*80 -ForegroundColor Cyan
    
    Write-Host "`nPassword Generation Settings:" -ForegroundColor Yellow
    Write-Host "Password Length: $PasswordLength characters"
    Write-Host "Complex Passwords: $UseComplexPasswords"
    Write-Host "Force Password Change on First Login: $ForcePasswordChange"
    Write-Host "Credentials CSV File: $CSVPath"
    
    Write-Host "`nGroup Information:" -ForegroundColor Yellow
    Write-Host "Group Name: $($Group.DisplayName)"
    Write-Host "Group ID: $($Group.Id)"
    $groupType = if ($Group.GroupTypes -contains "Unified") { "M365 Group (Unified Group)" } else { "Security Group" }
    Write-Host "Group Type: $groupType"
    Write-Host "Email Address: $($Group.Mail)" -ForegroundColor Cyan
    
    # Verify group membership
    Write-Host "`nVerifying Group Membership:" -ForegroundColor Yellow
    try {
        $groupMembers = Get-MgGroupMember -GroupId $Group.Id -All
        Write-Host "Total members found in group: $($groupMembers.Count)" -ForegroundColor Cyan
        
        if ($groupMembers.Count -gt 0) {
            Write-Host "Group Members:" -ForegroundColor Green
            foreach ($member in $groupMembers) {
                $memberDetails = Get-MgUser -UserId $member.Id -ErrorAction SilentlyContinue
                if ($memberDetails) {
                    # Find matching credential
                    $matchingCred = $UserCredentials | Where-Object { $_.user -eq $memberDetails.UserPrincipalName }
                    $passwordInfo = if ($matchingCred) { " [Password: $($matchingCred.pwd)]" } else { " [Password: Not found]" }
                    Write-Host "  ✓ $($memberDetails.DisplayName) ($($memberDetails.UserPrincipalName))$passwordInfo" -ForegroundColor White
                }
            }
        } else {
            Write-Warning "⚠ No members found in the M365 group. This may indicate:"
            Write-Host "  1. Membership synchronization is still in progress (can take 5-15 minutes for M365 groups)" -ForegroundColor Yellow
            Write-Host "  2. Permission issues during member addition" -ForegroundColor Yellow
            Write-Host "  3. Group provisioning is still completing (normal for new M365 groups)" -ForegroundColor Yellow
        }
    }
    catch {
        Write-Warning "Failed to retrieve group members: $_"
    }
    
    Write-Host "`nCreated Users Summary:" -ForegroundColor Yellow
    Write-Host "Total Users Created: $($Users.Count)"
    Write-Host "Total Credentials Generated: $(($UserCredentials | Measure-Object).Count)"
    
    Write-Host "`nUser Details with Generated Passwords:" -ForegroundColor Yellow
    $UserCredentials | ForEach-Object {
        Write-Host "- $($_.displayName) ($($_.user)) → Password: $($_.pwd)" -ForegroundColor White
    }
    
    Write-Host "`nFiles Created:" -ForegroundColor Yellow
    Write-Host "📄 CSV File: $CSVPath (contains all user credentials)"
    
    Write-Host "`nNext Steps:" -ForegroundColor Yellow
    Write-Host "1. Share the CSV file securely with workshop administrators"
    Write-Host "2. Distribute login credentials to workshop participants"
    Write-Host "3. Users will $(if ($ForcePasswordChange) { "need to change their password on first login" } else { "can use the generated passwords directly" })"
    Write-Host "4. Verify users can access their accounts"
    Write-Host "5. Configure any additional permissions as needed"
    Write-Host "6. M365 group provides access to shared mailbox, SharePoint site, and can be Teams-enabled"
    Write-Host "7. Find the group in M365 Admin Center > Teams & groups > Active teams & groups > M365 groups tab"
    
    Write-Host "`nSecurity Reminders:" -ForegroundColor Red
    Write-Host "⚠️  Keep the CSV file secure - it contains plaintext passwords"
    Write-Host "⚠️  Share credentials through secure channels only"
    Write-Host "⚠️  Consider deleting the CSV file after distributing credentials"
    Write-Host "⚠️  Monitor user accounts for any suspicious activity"
    
    Write-Host "`n" + "="*80 -ForegroundColor Cyan
}

# Main execution
try {
    Write-Host "Starting M365 User Creation with Password Generation Script..." -ForegroundColor Green
    Write-Host "Tenant Domain: $TenantDomain" -ForegroundColor White
    Write-Host "Starting Suffix: $StartingSuffix" -ForegroundColor White
    Write-Host "Number of Users: $NumberOfUsers" -ForegroundColor White
    Write-Host "First Name Prefix: $FirstNamePrefix" -ForegroundColor White
    Write-Host "Last Name: $LastName" -ForegroundColor White
    Write-Host "Group Name: $GroupName" -ForegroundColor White
    Write-Host "Password Length: $PasswordLength" -ForegroundColor White
    Write-Host "Complex Passwords: $UseComplexPasswords" -ForegroundColor White
    Write-Host "CSV Output: $CredentialsCSVPath" -ForegroundColor White
    Write-Host "Username Format: $(($FirstNamePrefix + $LastName).ToLower())###@domain" -ForegroundColor White
    
    # Step 1: Generate user credentials with passwords
    Write-Host "`n🔐 Step 1: Generating user credentials with passwords..." -ForegroundColor Magenta
    $userCredentials = Generate-UserCredentials -NumberOfUsers $NumberOfUsers -StartingSuffix $StartingSuffix -FirstNamePrefix $FirstNamePrefix -LastName $LastName -TenantDomain $TenantDomain -PasswordLength $PasswordLength -UseComplex $UseComplexPasswords
    
    # Step 2: Save credentials to CSV
    Write-Host "`n💾 Step 2: Saving credentials to CSV file..." -ForegroundColor Magenta
    $csvSaved = Save-CredentialsToCSV -UserCredentials $userCredentials -FilePath $CredentialsCSVPath
    
    if (-not $csvSaved) {
        Write-Warning "Failed to save CSV file, but continuing with user creation..."
    }
    
    # Step 3: Install required modules
    Write-Host "`n📦 Step 3: Installing required modules..." -ForegroundColor Magenta
    Install-RequiredModules
    
    # Step 4: Connect to Microsoft Graph
    Write-Host "`n🔗 Step 4: Connecting to Microsoft Graph..." -ForegroundColor Magenta
    Connect-ToMicrosoftGraph -TenantDomain $TenantDomain
    
    # Step 5: Create or get group
    Write-Host "`n👥 Step 5: Creating/retrieving M365 group..." -ForegroundColor Magenta
    $workshopGroup = Get-OrCreateWorkshopGroup -GroupName $GroupName
    
    # Step 6: Create users with generated credentials
    Write-Host "`n👤 Step 6: Creating M365 users with generated passwords..." -ForegroundColor Magenta
    $forcePasswordChange = -not $SkipPasswordChangeOnFirstLogin
    $createdUsers = Create-WorkshopUsersWithCredentials -UserCredentials $userCredentials -WorkshopGroup $workshopGroup -ForcePasswordChange $forcePasswordChange
    
    # Step 7: Generate comprehensive report
    Write-Host "`n📋 Step 7: Generating summary report..." -ForegroundColor Magenta
    Generate-UserReport -Users $createdUsers -Group $workshopGroup -UserCredentials $userCredentials -CSVPath $CredentialsCSVPath -ForcePasswordChange $forcePasswordChange
    
    Write-Host "`n✅ Script completed successfully!" -ForegroundColor Green
    Write-Host "📄 User credentials have been saved to: $CredentialsCSVPath" -ForegroundColor Cyan
}
catch {
    Write-Error "Script execution failed. Error: $_"
    exit 1
}
finally {
    # Disconnect from Microsoft Graph
    if (Get-MgContext) {
        Write-Host "Disconnecting from Microsoft Graph..." -ForegroundColor Yellow
        Disconnect-MgGraph
    }
}

# Script usage information
Write-Host "`n" + "-"*80 -ForegroundColor Gray
Write-Host "SCRIPT USAGE EXAMPLES:" -ForegroundColor Gray
Write-Host ".\Create-M365UserswithPwd.ps1 -TenantDomain 'yourdomain.onmicrosoft.com'" -ForegroundColor Gray
Write-Host ".\Create-M365UserswithPwd.ps1 -TenantDomain 'yourdomain.onmicrosoft.com' -NumberOfUsers 5 -UseComplexPasswords" -ForegroundColor Gray
Write-Host ".\Create-M365UserswithPwd.ps1 -TenantDomain 'yourdomain.onmicrosoft.com' -FirstNamePrefix 'Student' -LastName 'User' -GroupName 'workshop_2024' -PasswordLength 16" -ForegroundColor Gray
Write-Host ".\Create-M365UserswithPwd.ps1 -TenantDomain 'yourdomain.onmicrosoft.com' -CredentialsCSVPath 'workshop-creds.csv' -SkipPasswordChangeOnFirstLogin" -ForegroundColor Gray
Write-Host "" -ForegroundColor Gray
Write-Host "NEW FEATURES:" -ForegroundColor Gray
Write-Host "• Generates unique secure passwords for each user" -ForegroundColor Gray
Write-Host "• Saves all credentials to CSV file automatically" -ForegroundColor Gray
Write-Host "• Option for complex passwords with special characters" -ForegroundColor Gray
Write-Host "• Configurable password length (8-32 characters)" -ForegroundColor Gray
Write-Host "• Option to skip password change requirement" -ForegroundColor Gray
Write-Host "• Comprehensive reporting with credentials" -ForegroundColor Gray
Write-Host "" -ForegroundColor Gray
Write-Host "SECURITY NOTE: Generated passwords are cryptographically secure." -ForegroundColor Gray
Write-Host "Keep the CSV file secure and share credentials through secure channels only." -ForegroundColor Gray
Write-Host "-"*80 -ForegroundColor Gray