# M365 User Creation Script
# This script connects to Microsoft 365 and creates a configurable number of users with custom group assignment
# Usernames are created as firstnamelastname000@domain.com format
# Example: FirstName "John" + LastName "Smith" creates johnsmith001@domain.com with display name "John001 Smith"
# Users are automatically added to a specified group (default: workshop_01)
# Uses interactive authentication - you'll be prompted to sign in with admin credentials

param(
    [Parameter(Mandatory=$true, HelpMessage="Enter your tenant domain (e.g., contoso.onmicrosoft.com or contoso.com)")]
    [ValidateNotNullOrEmpty()]
    [string]$TenantDomain,
    
    [Parameter(Mandatory=$false, HelpMessage="Default password for created users")]
    [ValidatePattern("^(?=.*[a-z])(?=.*[A-Z])(?=.*\d)(?=.*[@$!%*?&])[A-Za-z\d@$!%*?&]{8,}$")]
    [string]$DefaultPassword = "TempPassword123!",
    
    [Parameter(Mandatory=$false, HelpMessage="Starting username suffix (e.g., 010 for player010)")]
    [ValidateRange(1, 999)]
    [int]$StartingSuffix = 1,
    
    [Parameter(Mandatory=$false, HelpMessage="Number of users to create")]
    [ValidateRange(1, 100)]
    [int]$NumberOfUsers = 10,
    
    [Parameter(Mandatory=$false, HelpMessage="First name prefix (e.g., 'John' for John001)")]
    [ValidateNotNullOrEmpty()]
    [string]$FirstNamePrefix = "John",
    
    [Parameter(Mandatory=$false, HelpMessage="Last name for all users (e.g., 'Smith')")]
    [ValidateNotNullOrEmpty()]
    [string]$LastName = "player",
    
    [Parameter(Mandatory=$false, HelpMessage="Group name for organizing users (e.g., 'workshop_01', 'training_group')")]
    [ValidateNotNullOrEmpty()]
    [string]$GroupName = "workshop_01"
)

# Validate input parameters
if ([string]::IsNullOrEmpty($TenantDomain)) {
    Write-Error "TenantDomain parameter is required. Please provide your tenant domain (e.g., contoso.onmicrosoft.com)"
    exit 1
}

# Calculate the ending suffix for display
$endingSuffix = $StartingSuffix + $NumberOfUsers - 1
$usernameFormat = ($FirstNamePrefix + $LastName).ToLower()
Write-Host "Will create users from $usernameFormat$($StartingSuffix.ToString('000'))@domain to $usernameFormat$($endingSuffix.ToString('000'))@domain" -ForegroundColor Cyan
Write-Host "Display names will be: $FirstNamePrefix### $LastName" -ForegroundColor Cyan
Write-Host "Group: $GroupName" -ForegroundColor Cyan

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
            
            $newGroup = New-MgGroup -DisplayName $GroupName -Description "Workshop M365 group for training users" -MailEnabled:$true -SecurityEnabled:$false -MailNickname $mailNickname -GroupTypes @("Unified")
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

# Function to create users
function Create-WorkshopUsers {
    param(
        [string]$DefaultPassword,
        [object]$WorkshopGroup
    )
    
    Write-Host "Creating workshop users..." -ForegroundColor Yellow
    
    # Get the domain from the current context
    $context = Get-MgContext
    $domain = (Get-MgDomain | Where-Object { $_.IsDefault -eq $true }).Id
    
    if (-not $domain) {
        Write-Warning "Could not determine default domain. Using provided tenant domain."
        $domain = $TenantDomain
    }
    
    $createdUsers = @()
    
    Write-Host "Creating $NumberOfUsers users starting from suffix $StartingSuffix" -ForegroundColor Cyan
    
    for ($i = 0; $i -lt $NumberOfUsers; $i++) {
        $currentSuffix = $StartingSuffix + $i
        $userNumber = $currentSuffix.ToString("000")
        $usernameBase = ($FirstNamePrefix + $LastName).ToLower()
        $userPrincipalName = "$usernameBase$userNumber@$domain"
        $displayName = "$FirstNamePrefix$userNumber $LastName"
        $firstName = "$FirstNamePrefix$userNumber"
        $lastName = $LastName
        
        Write-Host "Creating user: $userPrincipalName" -ForegroundColor Cyan
        
        try {
            # Check if user already exists
            $existingUser = Get-MgUser -Filter "userPrincipalName eq '$userPrincipalName'" -ErrorAction SilentlyContinue
            
            if ($existingUser) {
                Write-Warning "User $userPrincipalName already exists. Skipping creation."
                $createdUsers += $existingUser
                continue
            }
            
            # Create password profile
            $passwordProfile = @{
                Password = $DefaultPassword
                ForceChangePasswordNextSignIn = $true
            }
            
            $newUser = New-MgUser -UserPrincipalName $userPrincipalName -DisplayName $displayName -GivenName $firstName -Surname $lastName -MailNickname "$usernameBase$userNumber" -AccountEnabled:$true -PasswordProfile $passwordProfile -UsageLocation "US"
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
            Write-Error "Failed to create user $userPrincipalName. Error: $_"
            continue
        }
    }
    
    return $createdUsers
}

# Function to generate user summary report
function Generate-UserReport {
    param([array]$Users, [object]$Group)
    
    Write-Host "`n" + "="*80 -ForegroundColor Cyan
    Write-Host "USER CREATION SUMMARY REPORT" -ForegroundColor Cyan
    Write-Host "="*80 -ForegroundColor Cyan
    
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
                    Write-Host "  ✓ $($memberDetails.DisplayName) ($($memberDetails.UserPrincipalName))" -ForegroundColor White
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
    
    Write-Host "`nCreated Users:" -ForegroundColor Yellow
    Write-Host "Total Users: $($Users.Count)"
    Write-Host "Default Password: $DefaultPassword"
    Write-Host "Force Change Password: Yes (on first login)"
    
    Write-Host "`nUser Details:" -ForegroundColor Yellow
    $Users | ForEach-Object {
        Write-Host "- $($_.DisplayName) ($($_.UserPrincipalName))" -ForegroundColor White
    }
    
    Write-Host "`nNext Steps:" -ForegroundColor Yellow
    Write-Host "1. Users will need to change their password on first login"
    Write-Host "2. Verify users can access their accounts"
    Write-Host "3. Configure any additional permissions as needed"
    Write-Host "4. Share login credentials securely with workshop participants"
    Write-Host "5. M365 group provides access to shared mailbox, SharePoint site, and can be Teams-enabled"
    Write-Host "6. Find the group in M365 Admin Center > Teams & groups > Active teams & groups > M365 groups tab"
    
    Write-Host "`n" + "="*80 -ForegroundColor Cyan
}

# Main execution
try {
    Write-Host "Starting M365 User Creation Script..." -ForegroundColor Green
    Write-Host "Tenant Domain: $TenantDomain" -ForegroundColor White
    Write-Host "Default Password: $DefaultPassword" -ForegroundColor White
    Write-Host "Starting Suffix: $StartingSuffix" -ForegroundColor White
    Write-Host "Number of Users: $NumberOfUsers" -ForegroundColor White
    Write-Host "First Name Prefix: $FirstNamePrefix" -ForegroundColor White
    Write-Host "Last Name: $LastName" -ForegroundColor White
    Write-Host "Group Name: $GroupName" -ForegroundColor White
    Write-Host "Username Format: $(($FirstNamePrefix + $LastName).ToLower())###@domain" -ForegroundColor White
    
    # Install required modules
    Install-RequiredModules
    
    # Connect to Microsoft Graph
    Connect-ToMicrosoftGraph -TenantDomain $TenantDomain
    
    # Create or get group
    $workshopGroup = Get-OrCreateWorkshopGroup -GroupName $GroupName
    
    # Create users
    $createdUsers = Create-WorkshopUsers -DefaultPassword $DefaultPassword -WorkshopGroup $workshopGroup
    
    # Generate report
    Generate-UserReport -Users $createdUsers -Group $workshopGroup
    
    Write-Host "`nScript completed successfully!" -ForegroundColor Green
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
Write-Host "SCRIPT USAGE:" -ForegroundColor Gray
Write-Host ".\Create-M365Users.ps1 -TenantDomain 'yourdomain.onmicrosoft.com'" -ForegroundColor Gray
Write-Host ".\Create-M365Users.ps1 -TenantDomain 'yourdomain.onmicrosoft.com' -StartingSuffix 20 -NumberOfUsers 5" -ForegroundColor Gray
Write-Host ".\Create-M365Users.ps1 -TenantDomain 'yourdomain.onmicrosoft.com' -FirstNamePrefix 'John' -LastName 'Smith' -GroupName 'students_2024'" -ForegroundColor Gray
Write-Host ".\Create-M365Users.ps1 -TenantDomain 'yourcompany.com' -NumberOfUsers 15 -FirstNamePrefix 'User' -LastName 'Test' -GroupName 'training_batch1'" -ForegroundColor Gray
Write-Host ".\Create-M365Users.ps1 -TenantDomain 'yourdomain.onmicrosoft.com' -DefaultPassword 'CustomPassword123!' -StartingSuffix 100" -ForegroundColor Gray
Write-Host "" -ForegroundColor Gray
Write-Host "PARAMETER EXAMPLES:" -ForegroundColor Gray
Write-Host "• -FirstNamePrefix 'John' -LastName 'Smith' creates johnsmith001@domain.com" -ForegroundColor Gray
Write-Host "• Display name will be 'John001 Smith'" -ForegroundColor Gray
Write-Host "• -GroupName 'students_2024' creates/uses group named 'students_2024'" -ForegroundColor Gray
Write-Host "• -StartingSuffix 10 starts numbering from 010" -ForegroundColor Gray
Write-Host "• -NumberOfUsers 5 creates exactly 5 users" -ForegroundColor Gray
Write-Host "" -ForegroundColor Gray
Write-Host "NOTE: You will be prompted to authenticate interactively with admin credentials." -ForegroundColor Gray
Write-Host "Ensure you have User.ReadWrite.All, Group.ReadWrite.All, and Directory.ReadWrite.All permissions." -ForegroundColor Gray
Write-Host "-"*80 -ForegroundColor Gray