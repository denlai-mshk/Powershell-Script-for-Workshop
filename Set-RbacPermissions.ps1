param(
    [Parameter(Mandatory = $false)]
    [string]$CsvPath = "m365-user-credentials.csv",
    
    [Parameter(Mandatory = $false)]
    [string]$ConfigPath = "resources.cfg",
    
    [Parameter(Mandatory = $false)]
    [switch]$WhatIf,
    
    [Parameter(Mandatory = $false)]
    [switch]$SkipVMRbac,
    
    [Parameter(Mandatory = $false)]
    [string]$LogPath = "rbac-assignments.log"
)

# Function to write colored output
function Write-ColorOutput {
    param(
        [string]$Message,
        [ConsoleColor]$ForegroundColor = [ConsoleColor]::White
    )
    
    $currentColor = $Host.UI.RawUI.ForegroundColor
    $Host.UI.RawUI.ForegroundColor = $ForegroundColor
    Write-Host $Message
    $Host.UI.RawUI.ForegroundColor = $currentColor
}

# Function to read config file (reused pattern from existing scripts)
function Read-ConfigFile {
    param([string]$ConfigPath)
    
    $config = @{}
    if (Test-Path $ConfigPath) {
        Get-Content $ConfigPath | ForEach-Object {
            if ($_ -match "^([^=]+)=(.*)$") {
                $config[$matches[1]] = $matches[2]
            }
        }
    } else {
        Write-ColorOutput "Config file not found: $ConfigPath" -ForegroundColor Red
        exit 1
    }
    return $config
}

# Function to extract VM name from email (reused from existing scripts)
function Get-VMNameFromEmail {
    param([string]$EmailAddress)
    
    if ($EmailAddress -match "^([^@]+)@") {
        return $matches[1]
    }
    return $EmailAddress
}

# Function to get Azure AD user by email
function Get-AzureADUser {
    param([string]$EmailAddress)
    
    try {
        Write-ColorOutput "Looking up user: $EmailAddress" -ForegroundColor Cyan
        $user = Get-AzADUser -UserPrincipalName $EmailAddress -ErrorAction Stop
        if ($user) {
            Write-ColorOutput "  Found user: $($user.DisplayName) (ID: $($user.Id))" -ForegroundColor Green
            return $user
        }
    }
    catch {
        Write-ColorOutput "  Error finding user $EmailAddress : $($_.Exception.Message)" -ForegroundColor Red
        return $null
    }
    return $null
}

# Function to safely assign role (handles existing assignments)
function New-RoleAssignmentSafe {
    param(
        [string]$PrincipalId,
        [string]$RoleDefinitionName, 
        [string]$Scope,
        [string]$DisplayName = "",
        [switch]$WhatIf
    )
    
    $scopeDisplay = $Scope -replace ".*/", ""
    $logMessage = "  Assigning '$RoleDefinitionName' to '$DisplayName' on '$scopeDisplay'"
    
    if ($WhatIf) {
        Write-ColorOutput "$logMessage [WHAT-IF]" -ForegroundColor Yellow
        return @{ Success = $true; AlreadyExists = $false; Message = "What-If Mode" }
    }
    
    try {
        # Check if assignment already exists
        $existingAssignment = Get-AzRoleAssignment -ObjectId $PrincipalId -RoleDefinitionName $RoleDefinitionName -Scope $Scope -ErrorAction SilentlyContinue
        
        if ($existingAssignment) {
            Write-ColorOutput "$logMessage [ALREADY EXISTS]" -ForegroundColor Yellow
            return @{ Success = $true; AlreadyExists = $true; Message = "Role assignment already exists" }
        }
        
        # Create new role assignment
        Write-ColorOutput $logMessage -ForegroundColor Cyan
        New-AzRoleAssignment -ObjectId $PrincipalId -RoleDefinitionName $RoleDefinitionName -Scope $Scope -ErrorAction Stop | Out-Null
        Write-ColorOutput "$logMessage [SUCCESS]" -ForegroundColor Green
        
        return @{ Success = $true; AlreadyExists = $false; Message = "Role assigned successfully" }
    }
    catch {
        $errorMsg = $_.Exception.Message
        Write-ColorOutput "$logMessage [FAILED] - $errorMsg" -ForegroundColor Red
        return @{ Success = $false; AlreadyExists = $false; Message = $errorMsg }
    }
}

# Function to get VM managed identity
function Get-VMManagedIdentity {
    param(
        [string]$VMName,
        [string]$ResourceGroupName
    )
    
    try {
        Write-ColorOutput "Getting managed identity for VM: $VMName" -ForegroundColor Cyan
        $vm = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName -ErrorAction Stop
        
        if ($vm.Identity -and $vm.Identity.PrincipalId) {
            Write-ColorOutput "  Found system-assigned identity: $($vm.Identity.PrincipalId)" -ForegroundColor Green
            return $vm.Identity.PrincipalId
        } else {
            Write-ColorOutput "  No system-assigned managed identity found for VM: $VMName" -ForegroundColor Yellow
            return $null
        }
    }
    catch {
        Write-ColorOutput "  Error getting VM $VMName : $($_.Exception.Message)" -ForegroundColor Red
        return $null
    }
}

# Function to set user RBAC permissions
function Set-UserRbacPermissions {
    param(
        [string]$UserEmail,
        [hashtable]$ResourceConfig,
        [switch]$WhatIf
    )
    
    Write-ColorOutput "`nProcessing RBAC for user: $UserEmail" -ForegroundColor Magenta
    
    # Get user object
    $user = Get-AzureADUser -EmailAddress $UserEmail
    if (-not $user) {
        Write-ColorOutput "  User not found in Azure AD: $UserEmail" -ForegroundColor Red
        return @([PSCustomObject]@{
            User = $UserEmail
            Resource = "user-lookup"
            Role = "N/A"
            Success = $false
            AlreadyExists = $false
            Message = "User not found in Azure AD"
        })
    }
    
    $results = @()
    $vmName = Get-VMNameFromEmail -EmailAddress $UserEmail
    
    # Define role assignments
    $roleAssignments = @(
        @{ Resource = "aisearch"; Roles = @("Search Index Data Reader", "Search Service Contributor", "Search Index Data Contributor") },
        @{ Resource = "aifoundry"; Roles = @("Azure AI User") },
        @{ Resource = "storageaccount"; Roles = @("Storage Blob Data Contributor") }
    )
    
    # Process resource-based roles
    foreach ($assignment in $roleAssignments) {
        $resourceScope = $ResourceConfig[$assignment.Resource]
        if (-not $resourceScope) {
            Write-ColorOutput "  Warning: Resource '$($assignment.Resource)' not found in config" -ForegroundColor Yellow
            continue
        }
        
        foreach ($role in $assignment.Roles) {
            $result = New-RoleAssignmentSafe -PrincipalId $user.Id -RoleDefinitionName $role -Scope $resourceScope -DisplayName $user.DisplayName -WhatIf:$WhatIf
            $results += [PSCustomObject]@{
                User = $UserEmail
                Resource = $assignment.Resource
                Role = $role
                Success = $result.Success
                AlreadyExists = $result.AlreadyExists
                Message = $result.Message
            }
        }
    }
    
    # VM-specific role (Contributor on their own VM)
    $vmScope = "/subscriptions/$((($ResourceConfig.vnet -split '/')[2]))/resourceGroups/$($ResourceConfig.resourcegroup)/providers/Microsoft.Compute/virtualMachines/$vmName"
    $result = New-RoleAssignmentSafe -PrincipalId $user.Id -RoleDefinitionName "Contributor" -Scope $vmScope -DisplayName $user.DisplayName -WhatIf:$WhatIf
    $results += [PSCustomObject]@{
        User = $UserEmail
        Resource = "vm-$vmName"
        Role = "Contributor"
        Success = $result.Success
        AlreadyExists = $result.AlreadyExists
        Message = $result.Message
    }
    
    return $results
}

# Function to set VM RBAC permissions
function Set-VMRbacPermissions {
    param(
        [string]$VMName,
        [hashtable]$ResourceConfig,
        [switch]$WhatIf
    )
    
    Write-ColorOutput "`nProcessing RBAC for VM: $VMName" -ForegroundColor Magenta
    
    # Get VM managed identity
    $vmIdentityId = Get-VMManagedIdentity -VMName $VMName -ResourceGroupName $ResourceConfig.resourcegroup
    if (-not $vmIdentityId) {
        return @([PSCustomObject]@{
            User = "VM-$VMName"
            Resource = "aifoundry" 
            Role = "Azure AI User"
            Success = $false
            AlreadyExists = $false
            Message = "No managed identity found"
        })
    }
    
    # Assign Azure AI User role to AI Foundry
    $result = New-RoleAssignmentSafe -PrincipalId $vmIdentityId -RoleDefinitionName "Azure AI User" -Scope $ResourceConfig.aifoundry -DisplayName "VM-$VMName" -WhatIf:$WhatIf
    
    return @([PSCustomObject]@{
        User = "VM-$VMName"
        Resource = "aifoundry"
        Role = "Azure AI User"
        Success = $result.Success
        AlreadyExists = $result.AlreadyExists
        Message = $result.Message
    })
}

# Main execution
Write-ColorOutput "=== Azure RBAC Permission Assignment Script ===" -ForegroundColor White
Write-ColorOutput "Started at: $(Get-Date)" -ForegroundColor Gray

# Check prerequisites
Write-ColorOutput "`nChecking prerequisites..." -ForegroundColor White

# Check if logged in to Azure
try {
    $context = Get-AzContext
    if (-not $context) {
        Write-ColorOutput "Not logged in to Azure. Please run 'Connect-AzAccount' first." -ForegroundColor Red
        exit 1
    }
    Write-ColorOutput "Azure Context: $($context.Account.Id) - $($context.Subscription.Name)" -ForegroundColor Green
}
catch {
    Write-ColorOutput "Azure PowerShell module not available. Please install Az module." -ForegroundColor Red
    exit 1
}

# Read configuration
Write-ColorOutput "`nReading configuration..." -ForegroundColor White
$config = Read-ConfigFile -ConfigPath $ConfigPath
Write-ColorOutput "Configuration loaded from: $ConfigPath" -ForegroundColor Green

# Read CSV file
Write-ColorOutput "`nReading user credentials..." -ForegroundColor White
if (-not (Test-Path $CsvPath)) {
    Write-ColorOutput "CSV file not found: $CsvPath" -ForegroundColor Red
    exit 1
}

try {
    $users = Import-Csv $CsvPath
    Write-ColorOutput "Found $($users.Count) users in CSV file" -ForegroundColor Green
}
catch {
    Write-ColorOutput "Error reading CSV file: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

# Initialize results collection
$allResults = [System.Collections.ArrayList]@()
$userResults = [System.Collections.ArrayList]@()
$vmResults = [System.Collections.ArrayList]@()

if ($WhatIf) {
    Write-ColorOutput "`n*** RUNNING IN WHAT-IF MODE - NO CHANGES WILL BE MADE ***" -ForegroundColor Yellow
}

# Process user RBAC assignments
Write-ColorOutput "`n=== Processing User RBAC Assignments ===" -ForegroundColor White

foreach ($user in $users) {
    $email = $user.user  # CSV uses 'user' column, not 'email'
    if (-not $email) {
        Write-ColorOutput "Skipping row with missing email" -ForegroundColor Yellow
        continue
    }
    
    $results = Set-UserRbacPermissions -UserEmail $email -ResourceConfig $config -WhatIf:$WhatIf
    
    if ($results) {
        foreach ($result in $results) {
            # Only add valid PSCustomObjects with required properties
            if ($result -and $result.PSObject.Properties['User'] -and $result.PSObject.Properties['Resource'] -and $result.PSObject.Properties['Role']) {
                $null = $userResults.Add($result)
                $null = $allResults.Add($result)
            }
        }
    }
}

# Process VM RBAC assignments (if not skipped)
if (-not $SkipVMRbac) {
    Write-ColorOutput "`n=== Processing VM RBAC Assignments ===" -ForegroundColor White
    
    foreach ($user in $users) {
        $email = $user.user  # CSV uses 'user' column, not 'email'
        if (-not $email) { continue }
        
        $vmName = Get-VMNameFromEmail -EmailAddress $email
        $results = Set-VMRbacPermissions -VMName $vmName -ResourceConfig $config -WhatIf:$WhatIf
        if ($results) {
            foreach ($result in $results) {
                $null = $vmResults.Add($result)
                $null = $allResults.Add($result)
            }
        }
    }
} else {
    Write-ColorOutput "`nSkipping VM RBAC assignments as requested" -ForegroundColor Yellow
}

# Generate summary report
Write-ColorOutput "`n=== SUMMARY REPORT ===" -ForegroundColor White

$successCount = ($allResults | Where-Object { $_.Success }).Count
$failureCount = ($allResults | Where-Object { -not $_.Success }).Count  
$existingCount = ($allResults | Where-Object { $_.AlreadyExists }).Count

Write-ColorOutput "Total assignments processed: $($allResults.Count)" -ForegroundColor White
Write-ColorOutput "Successful assignments: $successCount" -ForegroundColor Green
Write-ColorOutput "Failed assignments: $failureCount" -ForegroundColor Red
Write-ColorOutput "Already existing: $existingCount" -ForegroundColor Yellow

if ($failureCount -gt 0) {
    Write-ColorOutput "`nFailed assignments:" -ForegroundColor Red
    $allResults | Where-Object { -not $_.Success } | ForEach-Object {
        $identifier = if ($_.User) { $_.User } else { $_.VM }
        Write-ColorOutput "  $identifier - $($_.Resource) - $($_.Role): $($_.Message)" -ForegroundColor Red
    }
}

# Export results to CSV
$resultsFile = "rbac-assignments-$(Get-Date -Format 'yyyyMMdd-HHmmss').csv"
$allResults | Export-Csv -Path $resultsFile -NoTypeInformation
Write-ColorOutput "`nDetailed results exported to: $resultsFile" -ForegroundColor Green

# Log to file if specified
if ($LogPath) {
    $logContent = @"
RBAC Assignment Log - $(Get-Date)
================================

Configuration: $ConfigPath
CSV File: $CsvPath
What-If Mode: $WhatIf
Skip VM RBAC: $SkipVMRbac

Results Summary:
- Total: $($allResults.Count)
- Success: $successCount  
- Failed: $failureCount
- Existing: $existingCount

Detailed Results:
$($allResults | ConvertTo-Csv -NoTypeInformation | Out-String)
"@
    
    $logContent | Out-File -FilePath $LogPath -Encoding UTF8
    Write-ColorOutput "Log saved to: $LogPath" -ForegroundColor Green
}

Write-ColorOutput "`nScript completed at: $(Get-Date)" -ForegroundColor Gray

if ($failureCount -gt 0) {
    exit 1
} else {
    exit 0
}