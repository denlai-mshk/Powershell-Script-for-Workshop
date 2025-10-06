# M365 User Creation Script
# This script connects to Microsoft 365 and creates a configurable number of users
# Fully customizable: username prefix, first name, last name, starting suffix, and user count
# Example: Create student001@domain.com with display name "John001 Smith"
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
    
    [Parameter(Mandatory=$false, HelpMessage="Username prefix (e.g., 'player' for player001@domain.com)")]
    [ValidateNotNullOrEmpty()]
    [string]$UsernamePrefix = "player",
    
    [Parameter(Mandatory=$false, HelpMessage="First name prefix (e.g., 'John' for John001)")]
    [ValidateNotNullOrEmpty()]
    [string]$FirstNamePrefix = "name",
    
    [Parameter(Mandatory=$false, HelpMessage="Last name for all users (e.g., 'Smith')")]
    [ValidateNotNullOrEmpty()]
    [string]$LastName = "player"
)

# Validate input parameters
if ([string]::IsNullOrEmpty($TenantDomain)) {
    Write-Error "TenantDomain parameter is required. Please provide your tenant domain (e.g., contoso.onmicrosoft.com)"
    exit 1
}

# Calculate the ending suffix for display
$endingSuffix = $StartingSuffix + $NumberOfUsers - 1
Write-Host "Will create users from $UsernamePrefix$($StartingSuffix.ToString('000')) to $UsernamePrefix$($endingSuffix.ToString('000'))" -ForegroundColor Cyan
Write-Host "Display names will be: $FirstNamePrefix### $LastName" -ForegroundColor Cyan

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

# Function to create or get the workshop group
function Get-OrCreateWorkshopGroup {
    param([string]$GroupName = "workshop_01")
    
    Write-Host "Checking for group: $GroupName" -ForegroundColor Yellow
    
    try {
        # Check if group exists
        $group = Get-MgGroup -Filter "displayName eq '$GroupName'" -ErrorAction SilentlyContinue
        
        if ($group) {
            Write-Host "Group '$GroupName' already exists with ID: $($group.Id)" -ForegroundColor Green
            return $group
        }
        else {
            Write-Host "Creating new group: $GroupName" -ForegroundColor Yellow
            
            # Create the group using individual parameters
            $newGroup = New-MgGroup -DisplayName $GroupName -Description "Workshop group for training users" -MailEnabled:$false -SecurityEnabled:$true -MailNickname ($GroupName.Replace("_", "").Replace("-", ""))
            Write-Host "Successfully created group '$GroupName' with ID: $($newGroup.Id)" -ForegroundColor Green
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
        $userPrincipalName = "$UsernamePrefix$userNumber@$domain"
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
            
            $newUser = New-MgUser -UserPrincipalName $userPrincipalName -DisplayName $displayName -GivenName $firstName -Surname $lastName -MailNickname "$UsernamePrefix$userNumber" -AccountEnabled:$true -PasswordProfile $passwordProfile -UsageLocation "US"
            Write-Host "Successfully created user: $($newUser.UserPrincipalName)" -ForegroundColor Green
            
            # Add user to workshop group
            if ($WorkshopGroup) {
                try {
                    $membershipParams = @{
                        "@odata.id" = "https://graph.microsoft.com/v1.0/directoryObjects/$($newUser.Id)"
                    }
                    New-MgGroupMember -GroupId $WorkshopGroup.Id -BodyParameter $membershipParams
                    Write-Host "Added $($newUser.UserPrincipalName) to group $($WorkshopGroup.DisplayName)" -ForegroundColor Green
                }
                catch {
                    Write-Warning "Failed to add user $($newUser.UserPrincipalName) to group. Error: $_"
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
    
    Write-Host "`n" + "="*80 -ForegroundColor Cyan
}

# Main execution
try {
    Write-Host "Starting M365 User Creation Script..." -ForegroundColor Green
    Write-Host "Tenant Domain: $TenantDomain" -ForegroundColor White
    Write-Host "Default Password: $DefaultPassword" -ForegroundColor White
    Write-Host "Starting Suffix: $StartingSuffix" -ForegroundColor White
    Write-Host "Number of Users: $NumberOfUsers" -ForegroundColor White
    Write-Host "Username Prefix: $UsernamePrefix" -ForegroundColor White
    Write-Host "First Name Prefix: $FirstNamePrefix" -ForegroundColor White
    Write-Host "Last Name: $LastName" -ForegroundColor White
    
    # Install required modules
    Install-RequiredModules
    
    # Connect to Microsoft Graph
    Connect-ToMicrosoftGraph -TenantDomain $TenantDomain
    
    # Create or get workshop group
    $workshopGroup = Get-OrCreateWorkshopGroup
    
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
Write-Host ".\Create-M365Users.ps1 -TenantDomain 'yourdomain.onmicrosoft.com' -UsernamePrefix 'student' -FirstNamePrefix 'John' -LastName 'Smith'" -ForegroundColor Gray
Write-Host ".\Create-M365Users.ps1 -TenantDomain 'yourcompany.com' -NumberOfUsers 15 -UsernamePrefix 'employee' -FirstNamePrefix 'User' -LastName 'Test'" -ForegroundColor Gray
Write-Host ".\Create-M365Users.ps1 -TenantDomain 'yourdomain.onmicrosoft.com' -DefaultPassword 'CustomPassword123!' -StartingSuffix 100" -ForegroundColor Gray
Write-Host "" -ForegroundColor Gray
Write-Host "NOTE: You will be prompted to authenticate interactively with admin credentials." -ForegroundColor Gray
Write-Host "Ensure you have User.ReadWrite.All, Group.ReadWrite.All, and Directory.ReadWrite.All permissions." -ForegroundColor Gray
Write-Host "-"*80 -ForegroundColor Gray