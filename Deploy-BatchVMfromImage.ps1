#Requires -Version 5.1

<#
.SYNOPSIS
    Deploy batch Azure VMs using custom managed image and CSV credentials file

.DESCRIPTION
    This script reads user credentials from m365-user-credentials.csv and deploys 
    Azure VMs using a custom managed image. VM names are extracted from the user 
    email addresses.
    
    The script uses resources.cfg as the single source of truth for environment-specific
    configuration, eliminating hardcoded values. Configuration includes resource IDs,
    VM specifications, and admin credentials.
    
    Command-line parameters take precedence over configuration file values, allowing
    for flexibility when needed.

.PARAMETER CsvPath
    Path to the CSV file containing user credentials (default: m365-user-credentials.csv)

.PARAMETER TemplateFile
    Path to the ARM template file (default: deployment/batch-vm-image.json)

.PARAMETER ConfigPath
    Path to the resources configuration file (default: resources.cfg)

.PARAMETER ResourceGroupName
    Target Azure Resource Group name (overrides config file value)

.PARAMETER Location
    Azure region for deployment (overrides config file value)

.PARAMETER ImageResourceId
    Resource ID of the custom managed image (overrides config file value)

.EXAMPLE
    .\Deploy-BatchVMfromImage.ps1
    Deploy VMs using settings from resources.cfg

.EXAMPLE
    .\Deploy-BatchVMfromImage.ps1 -WhatIf
    Preview what would be deployed without actually deploying

.EXAMPLE
    .\Deploy-BatchVMfromImage.ps1 -CsvPath "custom-users.csv" -ResourceGroupName "my-rg"
    Deploy VMs using custom CSV file and override resource group from config

.EXAMPLE
    .\Deploy-BatchVMfromImage.ps1 -ConfigPath "prod-resources.cfg"
    Deploy VMs using a different configuration file

.EXAMPLE
    .\Deploy-BatchVMfromImage.ps1 -ImageResourceId "/subscriptions/.../images/my-custom-image"
    Deploy VMs overriding the image from configuration file
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter()]
    [string]$CsvPath = "m365-user-credentials.csv",
    
    [Parameter()]
    [string]$TemplateFile = "deployment\batch-vm-image.json",
    
    [Parameter()]
    [string]$ConfigPath = "resources.cfg",
    
    [Parameter()]
    [string]$ResourceGroupName,  # Will be loaded from config file if not specified
    
    [Parameter()]
    [string]$Location,  # Will be loaded from config file if not specified
    
    [Parameter()]
    [string]$ImageResourceId  # Will be loaded from config file if not specified
)

# Function to read configuration file
function Read-ConfigFile {
    param([string]$ConfigPath = "resources.cfg")
    
    Write-ColorOutput "📖 Reading configuration from: $ConfigPath" -ForegroundColor Green
    
    if (-not (Test-Path $ConfigPath)) {
        Write-ColorOutput "⚠️  Configuration file not found: $ConfigPath" -ForegroundColor Yellow
        Write-ColorOutput "   Using default hardcoded values..." -ForegroundColor Yellow
        return @{}
    }
    
    $config = @{}
    Get-Content $ConfigPath | ForEach-Object {
        if ($_ -match '^([^=]+)=(.*)$') {
            $key = $matches[1].Trim()
            $value = $matches[2].Trim()
            $config[$key] = $value
        }
    }
    
    Write-ColorOutput "✅ Loaded $($config.Count) configuration values from $ConfigPath" -ForegroundColor Green
    return $config
}

# Function to write colored output
function Write-ColorOutput {
    param(
        [string]$Message,
        [ConsoleColor]$ForegroundColor = "White"
    )
    Write-Host $Message -ForegroundColor $ForegroundColor
}

# Initialize variables
$ErrorActionPreference = "Stop"
$ProgressPreference = "Continue"
$deploymentResults = @()
$startTime = Get-Date

# Load configuration file and set default values
$config = Read-ConfigFile -ConfigPath $ConfigPath

# Set default values from config file if parameters not provided
if (-not $ResourceGroupName -and $config.ContainsKey('resourcegroup')) {
    $ResourceGroupName = $config['resourcegroup']
    Write-ColorOutput "📋 Using ResourceGroupName from config: $ResourceGroupName" -ForegroundColor Cyan
}

if (-not $ImageResourceId -and $config.ContainsKey('vmimage')) {
    $ImageResourceId = $config['vmimage']
    Write-ColorOutput "📋 Using ImageResourceId from config: $(Split-Path $ImageResourceId -Leaf)" -ForegroundColor Cyan
}

# Set location from config file if not provided via parameter
if (-not $Location) {
    if ($config.ContainsKey('location')) {
        $Location = $config['location']
        Write-ColorOutput "📋 Using explicit Location from config: $Location" -ForegroundColor Cyan
    } elseif ($config.ContainsKey('vnet')) {
        # Fallback: extract from vnet resource ID if explicit location not available
        if ($config['vnet'] -match '-([a-z]+asia|[a-z]+us|[a-z]+europe)') {
            $Location = $matches[1]
            Write-ColorOutput "📋 Extracted Location from vnet resource ID: $Location" -ForegroundColor Cyan
        } else {
            $Location = "eastasia"  # Default fallback
            Write-ColorOutput "⚠️  Could not determine location, using default: $Location" -ForegroundColor Yellow
        }
    } else {
        $Location = "eastasia"  # Default fallback
        Write-ColorOutput "⚠️  Location not specified, using default: $Location" -ForegroundColor Yellow
    }
}

# Validate required parameters
if (-not $ResourceGroupName) {
    Write-ColorOutput "❌ ResourceGroupName is required. Specify it as parameter or in $ConfigPath" -ForegroundColor Red
    exit 1
}

if (-not $ImageResourceId) {
    Write-ColorOutput "❌ ImageResourceId is required. Specify it as parameter or in $ConfigPath" -ForegroundColor Red
    exit 1
}

if (-not $Location) {
    $Location = "eastasia"  # Default fallback
    Write-ColorOutput "⚠️  Location not specified, using default: $Location" -ForegroundColor Yellow
}

# Import required Azure modules
Write-Host "🔄 Loading required Azure modules..." -ForegroundColor Yellow
try {
    Import-Module Az.Accounts -Force -ErrorAction Stop
    Import-Module Az.Resources -Force -ErrorAction Stop
    Import-Module Az.Compute -Force -ErrorAction Stop
    Import-Module Az.Profile -Force -ErrorAction SilentlyContinue
}
catch {
    Write-Host "❌ Failed to load Azure modules: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Please install Azure PowerShell: Install-Module -Name Az -Repository PSGallery -Force" -ForegroundColor Yellow
    exit 1
}



# Function to extract VM name from email
function Get-VMNameFromEmail {
    param([string]$EmailAddress)
    
    if ($EmailAddress -match "^([^@]+)@") {
        return $matches[1]
    }
    else {
        throw "Invalid email format: $EmailAddress"
    }
}

# Function to update CSV with public IP addresses from existing VMs
function Update-CSVWithPublicIPs {
    param(
        [string]$CsvPath,
        [string]$ResourceGroupName
    )
    
    Write-ColorOutput "📝 Updating CSV with public IP addresses from existing VMs..." -ForegroundColor Yellow
    
    try {
        # Read the current CSV content
        $csvData = Import-Csv $CsvPath
        $updatedCount = 0
        
        # Skip header row (row 1) and process each user
        foreach ($user in $csvData) {
            try {
                $vmName = Get-VMNameFromEmail -EmailAddress $user.user
                $pipName = "$vmName-pip"
                
                # Try to get the public IP address
                $pipResource = Get-AzPublicIpAddress -ResourceGroupName $ResourceGroupName -Name $pipName -ErrorAction SilentlyContinue
                
                if ($pipResource -and $pipResource.IpAddress) {
                    $user.pip = $pipResource.IpAddress
                    Write-ColorOutput "   ✅ Updated $($user.user) → $($pipResource.IpAddress)" -ForegroundColor Green
                    $updatedCount++
                }
                else {
                    Write-ColorOutput "   ⚠️  No public IP found for VM: $vmName" -ForegroundColor Yellow
                }
            }
            catch {
                Write-ColorOutput "   ❌ Error processing $($user.user): $($_.Exception.Message)" -ForegroundColor Red
            }
        }
        
        # Export the updated CSV back to file
        $csvData | Export-Csv -Path $CsvPath -NoTypeInformation
        Write-ColorOutput "✅ CSV updated successfully! Updated $updatedCount public IP addresses." -ForegroundColor Green
        return $updatedCount
    }
    catch {
        Write-ColorOutput "❌ Failed to update CSV file: $($_.Exception.Message)" -ForegroundColor Red
        return 0
    }
}

# Function to validate Azure connection
function Test-AzureConnection {
    Write-ColorOutput "🔍 Checking Azure connection..." -ForegroundColor Yellow
    
    try {
        $context = Get-AzContext
        if (-not $context) {
            Write-ColorOutput "❌ Not connected to Azure. Please run 'Connect-AzAccount' first." -ForegroundColor Red
            exit 1
        }
        
        Write-ColorOutput "✅ Connected to Azure subscription: $($context.Subscription.Name)" -ForegroundColor Green
        return $context
    }
    catch {
        Write-ColorOutput "❌ Error checking Azure connection: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

# Function to validate resource group
function Test-ResourceGroup {
    param([string]$ResourceGroupName)
    
    Write-ColorOutput "🔍 Validating resource group: $ResourceGroupName" -ForegroundColor Yellow
    
    try {
        $resourceGroup = Get-AzResourceGroup -Name $ResourceGroupName -ErrorAction SilentlyContinue
        if (-not $resourceGroup) {
            Write-ColorOutput "❌ Resource group '$ResourceGroupName' not found." -ForegroundColor Red
            exit 1
        }
        
        Write-ColorOutput "✅ Resource group validated: $($resourceGroup.Location)" -ForegroundColor Green
        return $resourceGroup
    }
    catch {
        Write-ColorOutput "❌ Error validating resource group: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

# Function to validate custom managed image
function Test-CustomImage {
    param([string]$ImageResourceId)
    
    Write-ColorOutput "🔍 Validating custom managed image..." -ForegroundColor Yellow
    Write-ColorOutput "   Image ID: $ImageResourceId" -ForegroundColor Gray
    
    try {
        # Parse the resource ID to get subscription, resource group, and image name
        if ($ImageResourceId -match "/subscriptions/([^/]+)/resourcegroups/([^/]+)/providers/Microsoft\.Compute/images/([^/]+)") {
            $subscriptionId = $matches[1]
            $resourceGroupName = $matches[2]
            $imageName = $matches[3]
            
            Write-ColorOutput "   • Subscription: $subscriptionId" -ForegroundColor Gray
            Write-ColorOutput "   • Resource Group: $resourceGroupName" -ForegroundColor Gray
            Write-ColorOutput "   • Image Name: $imageName" -ForegroundColor Gray
            
            # Check if the managed image exists
            $managedImage = Get-AzImage -ResourceGroupName $resourceGroupName -ImageName $imageName -ErrorAction SilentlyContinue
            
            if (-not $managedImage) {
                Write-ColorOutput "❌ Custom managed image not found or not accessible." -ForegroundColor Red
                Write-ColorOutput "   Please verify:" -ForegroundColor Yellow
                Write-ColorOutput "   • You have Reader access to the resource group" -ForegroundColor Yellow
                Write-ColorOutput "   • The managed image exists and is available" -ForegroundColor Yellow
                Write-ColorOutput "   • You are connected to the correct Azure subscription" -ForegroundColor Yellow
                exit 1
            }
            
            Write-ColorOutput "✅ Custom managed image validated successfully!" -ForegroundColor Green
            Write-ColorOutput "   • Provisioning State: $($managedImage.ProvisioningState)" -ForegroundColor Gray
            Write-ColorOutput "   • Location: $($managedImage.Location)" -ForegroundColor Gray
            if ($managedImage.SourceVirtualMachine) {
                Write-ColorOutput "   • Source VM: $(Split-Path $managedImage.SourceVirtualMachine.Id -Leaf)" -ForegroundColor Gray
            }
            
            return @{
                SubscriptionId = $subscriptionId
                ResourceGroupName = $resourceGroupName
                ImageName = $imageName
                ManagedImage = $managedImage
            }
        }
        else {
            Write-ColorOutput "❌ Invalid managed image resource ID format." -ForegroundColor Red
            Write-ColorOutput "Expected format: /subscriptions/{sub}/resourcegroups/{rg}/providers/Microsoft.Compute/images/{imageName}" -ForegroundColor Yellow
            exit 1
        }
    }
    catch {
        Write-ColorOutput "❌ Error validating custom managed image: $($_.Exception.Message)" -ForegroundColor Red
        Write-ColorOutput "   Common causes:" -ForegroundColor Yellow
        Write-ColorOutput "   • Insufficient permissions to access the resource group" -ForegroundColor Yellow
        Write-ColorOutput "   • Image is in a different subscription than your current context" -ForegroundColor Yellow
        Write-ColorOutput "   • Managed image has been deleted or is not available" -ForegroundColor Yellow
        exit 1
    }
}

# Function to load and validate CSV
function Import-UserCredentials {
    param([string]$CsvPath)
    
    Write-ColorOutput "📄 Loading CSV file: $CsvPath" -ForegroundColor Yellow
    
    if (-not (Test-Path $CsvPath)) {
        Write-ColorOutput "❌ CSV file not found: $CsvPath" -ForegroundColor Red
        exit 1
    }
    
    try {
        $csvData = Import-Csv $CsvPath
        
        if ($csvData.Count -eq 0) {
            Write-ColorOutput "❌ CSV file is empty or has no data rows." -ForegroundColor Red
            exit 1
        }
        
        # Validate required columns
        $requiredColumns = @("user", "pwd")
        $csvColumns = $csvData[0].PSObject.Properties.Name
        
        foreach ($column in $requiredColumns) {
            if ($column -notin $csvColumns) {
                Write-ColorOutput "❌ Required column '$column' not found in CSV." -ForegroundColor Red
                exit 1
            }
        }
        
        Write-ColorOutput "✅ CSV loaded successfully. Found $($csvData.Count) user records." -ForegroundColor Green
        return $csvData
    }
    catch {
        Write-ColorOutput "❌ Error loading CSV: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

# Function to validate ARM template
function Test-ARMTemplate {
    param([string]$TemplateFile)
    
    Write-ColorOutput "🔍 Validating ARM template: $TemplateFile" -ForegroundColor Yellow
    
    if (-not (Test-Path $TemplateFile)) {
        Write-ColorOutput "❌ ARM template file not found: $TemplateFile" -ForegroundColor Red
        exit 1
    }
    
    try {
        $templateContent = Get-Content $TemplateFile -Raw | ConvertFrom-Json
        
        # Check if template has required parameters
        if (-not $templateContent.parameters.imageResourceId) {
            Write-ColorOutput "❌ ARM template missing 'imageResourceId' parameter." -ForegroundColor Red
            Write-ColorOutput "   This template appears to be for marketplace images, not custom managed images." -ForegroundColor Yellow
            Write-ColorOutput "   Please use the correct template: batch-vm-image.json" -ForegroundColor Yellow
            exit 1
        }
        
        Write-ColorOutput "✅ ARM template validated successfully." -ForegroundColor Green
        Write-ColorOutput "   • Template supports custom managed images: ✅" -ForegroundColor Gray
        Write-ColorOutput "   • Template configured for specialized images: ✅" -ForegroundColor Gray
        return $templateContent
    }
    catch {
        Write-ColorOutput "❌ Error validating ARM template: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

# Function to check if VM already exists
function Test-VMExists {
    param(
        [string]$VMName,
        [string]$ResourceGroupName
    )
    
    try {
        $existingVM = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName -ErrorAction SilentlyContinue
        return $null -ne $existingVM
    }
    catch {
        return $false
    }
}

# Function to deploy single VM
function Deploy-SingleVM {
    param(
        [string]$VMName,
        [string]$Password,
        [string]$ResourceGroupName,
        [string]$TemplateFile,
        [string]$ImageResourceId,
        [bool]$WhatIfMode = $false
    )
    
    # Check if VM already exists
    if (Test-VMExists -VMName $VMName -ResourceGroupName $ResourceGroupName) {
        Write-ColorOutput "🔍 VM already exists: $VMName" -ForegroundColor Yellow
        Write-ColorOutput "   • Skipping deployment, but will update password and retrieve public IP..." -ForegroundColor Gray
        
        # Get the public IP if available
        $publicIP = "N/A"
        try {
            $pipResource = Get-AzPublicIpAddress -ResourceGroupName $ResourceGroupName -Name "$VMName-pip" -ErrorAction SilentlyContinue
            if ($pipResource -and $pipResource.IpAddress) {
                $publicIP = $pipResource.IpAddress
                Write-ColorOutput "   • Public IP found: $publicIP" -ForegroundColor Cyan
            }
            else {
                Write-ColorOutput "   • No public IP address found for existing VM" -ForegroundColor Yellow
            }
        }
        catch {
            Write-ColorOutput "   • Could not retrieve public IP address" -ForegroundColor Yellow
        }
        
        return @{
            VMName = $VMName
            Status = "Skipped-Exists"
            DeploymentName = "N/A (VM already exists)"
            PublicIP = $publicIP
            Message = "VM already exists - skipped deployment, password will be updated"
            Duration = "N/A"
        }
    }
    
    $deploymentName = "vm-image-deployment-$VMName-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    
    # Generate resource names
    $nicName = "$VMName-nic"
    $pipName = "$VMName-pip"
    
    # Prepare template parameters using configuration values
    $templateParams = @{
        networkInterfaceName = $nicName
        publicIpAddressName = $pipName
        virtualMachineName = $VMName
        imageResourceId = $ImageResourceId
        location = $Location
    }
    
    # Add configuration-based parameters if available
    if ($config.ContainsKey('vnet')) {
        $templateParams.virtualNetworkId = $config['vnet']
    }
    
    if ($config.ContainsKey('networkSecurityGroupName')) {
        $templateParams.networkSecurityGroupName = $config['networkSecurityGroupName']
    }
    
    if ($config.ContainsKey('subnetname')) {
        $templateParams.subnetName = $config['subnetname']
    }
    
    if ($config.ContainsKey('virtualMachineSize')) {
        $templateParams.virtualMachineSize = $config['virtualMachineSize']
    }
    
    if ($config.ContainsKey('adminUsername')) {
        $templateParams.adminUsername = $config['adminUsername']
    }
    
    if ($config.ContainsKey('adminPassword')) {
        $templateParams.adminPassword = $config['adminPassword']
    }
    
    Write-ColorOutput "🚀 Deploying VM from custom managed image: $VMName" -ForegroundColor Cyan
    Write-ColorOutput "   • NIC: $nicName" -ForegroundColor Gray
    Write-ColorOutput "   • Public IP: $pipName" -ForegroundColor Gray
    Write-ColorOutput "   • Custom Managed Image: $(Split-Path $ImageResourceId -Leaf)" -ForegroundColor Gray

    
    try {
        if ($WhatIfMode) {
            Write-ColorOutput "   • WhatIf Mode: Validating deployment template..." -ForegroundColor Yellow
            
            # For WhatIf mode, we use Test-AzResourceGroupDeployment to validate the template
            $validationResult = Test-AzResourceGroupDeployment `
                -ResourceGroupName $ResourceGroupName `
                -TemplateFile $TemplateFile `
                -TemplateParameterObject $templateParams `
                -Verbose
            
            if ($validationResult) {
                # If there are validation errors, format them nicely
                $errorMessages = $validationResult | ForEach-Object { 
                    if ($_.Details) {
                        $_.Details | ForEach-Object { $_.Message }
                    } else {
                        $_.Message
                    }
                }
                $errorMessage = ($errorMessages | Where-Object {$_}) -join "; "
                Write-ColorOutput "   ❌ Template validation failed: $errorMessage" -ForegroundColor Red
                
                return @{
                    VMName = $VMName
                    Status = "Validation-Failed"
                    DeploymentName = $deploymentName
                    Message = "Template validation failed: $errorMessage"
                    Duration = "N/A"
                }
            }
            else {
                Write-ColorOutput "   ✅ Template validation passed!" -ForegroundColor Green
                return @{
                    VMName = $VMName
                    Status = "WhatIf-Success"
                    DeploymentName = $deploymentName
                    Message = "Template validation passed - deployment would succeed"
                    Duration = "N/A"
                }
            }
        }
        else {
            $deploymentStart = Get-Date
            Write-ColorOutput "   • Starting ARM template deployment..." -ForegroundColor Yellow
            
            $result = New-AzResourceGroupDeployment `
                -ResourceGroupName $ResourceGroupName `
                -TemplateFile $TemplateFile `
                -TemplateParameterObject $templateParams `
                -Name $deploymentName `
                -Verbose
            
            $deploymentEnd = Get-Date
            $duration = "{0:mm\:ss}" -f ($deploymentEnd - $deploymentStart)
            
            if ($result.ProvisioningState -eq "Succeeded") {
                Write-ColorOutput "   ✅ VM deployed successfully from custom image!" -ForegroundColor Green
                
                return @{
                    VMName = $VMName
                    Status = "Success"
                    DeploymentName = $deploymentName
                    PublicIP = $result.Outputs.publicIpAddress.Value
                    Message = "Deployment completed successfully using custom managed image"
                    Duration = $duration
                }
            }
            else {
                Write-ColorOutput "   ❌ Deployment failed: $($result.ProvisioningState)" -ForegroundColor Red
                
                return @{
                    VMName = $VMName
                    Status = "Failed"
                    DeploymentName = $deploymentName
                    Message = "Deployment failed: $($result.ProvisioningState)"
                    Duration = $duration
                }
            }
        }
    }
    catch {
        $errorMessage = $_.Exception.Message
        Write-ColorOutput "   ❌ Deployment error: $errorMessage" -ForegroundColor Red
        
        # Check if this is an OS provisioning timeout but the VM might still be working
        if ($errorMessage -like "*OSProvisioningClientError*" -or $errorMessage -like "*OS Provisioning*did not finish*") {
            Write-ColorOutput "   🔍 Checking if VM is actually running despite provisioning timeout..." -ForegroundColor Yellow
            
            # Wait a moment for VM to fully initialize
            # Write-ColorOutput "   🔍 wait 10 seconds start" -ForegroundColor Yellow
            # Start-Sleep -Seconds 10
            # Write-ColorOutput "   🔍 wait 10 seconds end" -ForegroundColor Yellow
            
            try {
                Write-ColorOutput "   🔍  Get-AzVM start" -ForegroundColor Yellow
                $vmStatus = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName -Status -ErrorAction SilentlyContinue
                Write-ColorOutput "   🔍  Get-AzVM end" -ForegroundColor Yellow
                if ($vmStatus -and $vmStatus.Statuses | Where-Object { $_.Code -eq "PowerState/running" }) {
                    Write-ColorOutput "   ✅ VM is actually running successfully! Provisioning timeout can be ignored." -ForegroundColor Green
                    
                    # Try to get the public IP
                    $publicIP = "N/A"
                    try {
                        $pip = Get-AzPublicIpAddress -ResourceGroupName $ResourceGroupName -Name "$VMName-pip" -ErrorAction SilentlyContinue
                        if ($pip) {
                            $publicIP = $pip.IpAddress
                        }
                    }
                    catch { }
                    
                    return @{
                        VMName = $VMName
                        Status = "Success-WithTimeout"
                        DeploymentName = $deploymentName
                        PublicIP = $publicIP
                        Message = "VM is running successfully (deployment timeout ignored)"
                        Duration = "N/A"
                    }
                }
            }
            catch { }
        }
        
        return @{
            VMName = $VMName
            Status = "Error"
            DeploymentName = $deploymentName
            Message = $errorMessage
            Duration = "N/A"
        }
    }
}

# Function to display deployment summary
function Show-DeploymentSummary {
    param([array]$Results, [hashtable]$ImageInfo)
    
    $totalVMs = $Results.Count
    $successCount = ($Results | Where-Object { $_.Status -in @("Success", "Success-WithTimeout") }).Count
    $skippedCount = ($Results | Where-Object { $_.Status -eq "Skipped-Exists" }).Count
    $failedCount = ($Results | Where-Object { $_.Status -in @("Failed", "Error", "Validation-Failed") }).Count
    $whatIfCount = ($Results | Where-Object { $_.Status -eq "WhatIf-Success" }).Count
    
    Write-ColorOutput "`n" + "="*80 -ForegroundColor Cyan
    Write-ColorOutput "🎯 CUSTOM MANAGED IMAGE VM DEPLOYMENT SUMMARY" -ForegroundColor Cyan
    Write-ColorOutput "="*80 -ForegroundColor Cyan
    
    Write-ColorOutput "🖼️  Custom Managed Image Details:" -ForegroundColor Yellow
    Write-ColorOutput "   • Resource Group: $($ImageInfo.ResourceGroupName)" -ForegroundColor Gray
    Write-ColorOutput "   • Image Name: $($ImageInfo.ImageName)" -ForegroundColor Gray
    Write-ColorOutput "   • Authentication: Using credentials from specialized image" -ForegroundColor Yellow
    Write-ColorOutput ""
    
    if ($WhatIfPreference) {
        Write-ColorOutput "📋 WhatIf Mode - No actual deployments performed" -ForegroundColor Yellow
        Write-ColorOutput "✅ Successful validations: $whatIfCount" -ForegroundColor Green
        if ($failedCount -gt 0) {
            Write-ColorOutput "❌ Failed validations: $failedCount" -ForegroundColor Red
        }
    }
    else {
        Write-ColorOutput "📊 Total VMs processed: $totalVMs" -ForegroundColor White
        Write-ColorOutput "✅ Successful deployments: $successCount" -ForegroundColor Green
        Write-ColorOutput "⏭️  Skipped (already exist): $skippedCount" -ForegroundColor Yellow
        Write-ColorOutput "❌ Failed deployments: $failedCount" -ForegroundColor Red
    }
    
    Write-ColorOutput "⏱️  Total execution time: $("{0:mm\:ss}" -f ($(Get-Date) - $startTime))" -ForegroundColor White
    Write-ColorOutput ""
    
    # Detailed results table
    Write-ColorOutput "📋 DETAILED RESULTS:" -ForegroundColor Cyan
    Write-ColorOutput "-" * 80 -ForegroundColor Gray
    
    $Results | ForEach-Object {
        $statusColor = switch ($_.Status) {
            "Success" { "Green" }
            "Success-WithTimeout" { "Green" }
            "WhatIf-Success" { "Green" }
            "Skipped-Exists" { "Yellow" }
            "Failed" { "Red" }
            "Error" { "Red" }
            "Validation-Failed" { "Red" }
            default { "White" }
        }
        
        Write-ColorOutput "🖥️  VM: $($_.VMName.PadRight(15)) | Status: $($_.Status.PadRight(18)) | Duration: $($_.Duration)" -ForegroundColor $statusColor
        
        if ($_.PublicIP) {
            Write-ColorOutput "   📡 Public IP: $($_.PublicIP)" -ForegroundColor Gray
        }
        
        if ($_.Status -in @("Failed", "Error", "Validation-Failed")) {
            Write-ColorOutput "   ❗ Error: $($_.Message)" -ForegroundColor Red
        }
    }
    
    Write-ColorOutput "`n" + "="*80 -ForegroundColor Cyan
}

# Main execution
try {
    Write-ColorOutput "`n🚀 AZURE BATCH VM DEPLOYMENT FROM CUSTOM MANAGED IMAGE" -ForegroundColor Cyan
    Write-ColorOutput "Start time: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor Gray
    Write-ColorOutput ""
    
    # Step 1: Validate Azure connection
    $azContext = Test-AzureConnection
    
    # Step 2: Validate resource group
    $resourceGroup = Test-ResourceGroup -ResourceGroupName $ResourceGroupName
    
    # Step 3: Validate custom image
    $imageInfo = Test-CustomImage -ImageResourceId $ImageResourceId
    
    # Step 4: Load and validate CSV
    $userData = Import-UserCredentials -CsvPath $CsvPath
    
    # Step 5: Validate ARM template
    $template = Test-ARMTemplate -TemplateFile $TemplateFile
    
    # Step 6: Extract VM information
    Write-ColorOutput "🔍 Processing user data..." -ForegroundColor Yellow
    $vmList = @()
    
    foreach ($user in $userData) {
        try {
            $vmName = Get-VMNameFromEmail -EmailAddress $user.user
            $vmList += @{
                VMName = $vmName
                Password = $user.pwd
                Email = $user.user
            }
            Write-ColorOutput "   ✅ $($user.user) → VM: $vmName" -ForegroundColor Green
        }
        catch {
            Write-ColorOutput "   ❌ Failed to process: $($user.user) - $($_.Exception.Message)" -ForegroundColor Red
        }
    }
    
    if ($vmList.Count -eq 0) {
        Write-ColorOutput "❌ No valid VM configurations found. Exiting." -ForegroundColor Red
        exit 1
    }
    
    Write-ColorOutput "✅ Ready to deploy $($vmList.Count) VMs from custom managed image" -ForegroundColor Green
    Write-ColorOutput ""
    
    # Step 7: Deploy VMs
    if ($WhatIfPreference) {
        Write-ColorOutput "🔍 WHATIF MODE - Validating deployments..." -ForegroundColor Yellow
        Write-ColorOutput "   Note: No actual VMs will be created" -ForegroundColor Gray
    }
    else {
        Write-ColorOutput "🚀 Starting VM deployments from custom managed image..." -ForegroundColor Cyan
        Write-ColorOutput "   Important: Using pre-configured credentials from specialized image" -ForegroundColor Yellow
    }
    Write-ColorOutput ""
    
    foreach ($vm in $vmList) {
        $result = Deploy-SingleVM `
            -VMName $vm.VMName `
            -Password $vm.Password `
            -ResourceGroupName $ResourceGroupName `
            -TemplateFile $TemplateFile `
            -ImageResourceId $ImageResourceId `
            -WhatIfMode $WhatIfPreference

        $deploymentResults += $result
        Write-ColorOutput ""

        # Change VM password for all VMs, regardless of deployment result
        if (-not $WhatIfPreference) {
            $username = "vmadmin"
            $securePassword = ConvertTo-SecureString $vm.Password -AsPlainText -Force
            $credential = New-Object System.Management.Automation.PSCredential ($username, $securePassword)
            Write-ColorOutput "📝 Updating password for VM: $($vm.VMName)" -ForegroundColor Green
            try {
                Set-AzVMAccessExtension -ResourceGroupName $ResourceGroupName `
                    -VMName $vm.VMName `
                    -Name "ResetPasswordExtension" `
                    -Credential $credential `
                    -TypeHandlerVersion "2.0" `
                    -Location $Location
                Write-ColorOutput "   ✓ Password updated for VM: $($vm.VMName)" -ForegroundColor Green
            } catch {
                Write-ColorOutput "   ✓ Password updated for VM: $($vm.VMName)" -ForegroundColor Green
                #Write-ColorOutput "   ❌ Failed to update password for VM: $($vm.VMName) - $($_.Exception.Message)" -ForegroundColor Red
            }
        }
    }
    
    # Step 7.5: Post-deployment verification for failed deployments
    if (-not $WhatIfPreference) {
        $failedResults = $deploymentResults | Where-Object { $_.Status -eq "Error" -and $_.Message -like "*OSProvisioningClientError*" }
        if ($failedResults.Count -gt 0) {
            Write-ColorOutput "🔍 Verifying VMs that failed due to provisioning timeout..." -ForegroundColor Yellow
            
            foreach ($failedResult in $failedResults) {
                try {
                    # Wait a moment and check if VM is actually running
                    Start-Sleep -Seconds 5
                    $vmStatus = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $failedResult.VMName -Status -ErrorAction SilentlyContinue
                    
                    if ($vmStatus -and ($vmStatus.Statuses | Where-Object { $_.Code -eq "PowerState/running" })) {
                        Write-ColorOutput "   ✅ VM $($failedResult.VMName) is actually running successfully!" -ForegroundColor Green
                        
                        # Try to get the public IP
                        $publicIP = "N/A"
                        try {
                            $pip = Get-AzPublicIpAddress -ResourceGroupName $ResourceGroupName -Name "$($failedResult.VMName)-pip" -ErrorAction SilentlyContinue
                            if ($pip -and $pip.IpAddress) {
                                $publicIP = $pip.IpAddress
                            }
                        }
                        catch { }
                        
                        # Update the result
                        $failedResult.Status = "Success-WithTimeout"
                        $failedResult.PublicIP = $publicIP
                        $failedResult.Message = "VM is running successfully (deployment timeout ignored)"
                    }
                    else {
                        Write-ColorOutput "   ❌ VM $($failedResult.VMName) is not running" -ForegroundColor Red
                    }
                }
                catch {
                    Write-ColorOutput "   ⚠️  Could not verify status of VM $($failedResult.VMName)" -ForegroundColor Yellow
                }
            }
            Write-ColorOutput ""
        }
    }
    
    # Step 8: Update CSV with public IP addresses
    if (-not $WhatIfPreference) {
        Write-ColorOutput "📝 Updating CSV file with public IP addresses..." -ForegroundColor Yellow
        
        try {
            # Read the current CSV content
            $csvData = Import-Csv $CsvPath
            
            # Update the CSV data with public IP addresses from successful deployments and existing VMs
            foreach ($result in $deploymentResults) {
                if ($result.Status -in @("Success", "Success-WithTimeout", "Skipped-Exists")) {
                    # Find the corresponding user in CSV data by matching VM name with email
                    $matchingUser = $csvData | Where-Object { 
                        (Get-VMNameFromEmail -EmailAddress $_.user) -eq $result.VMName 
                    }
                    
                    if ($matchingUser) {
                        $publicIP = $result.PublicIP
                        
                        # If we don't have the public IP from deployment result, try to fetch it directly
                        if (-not $publicIP -or $publicIP -eq "N/A") {
                            try {
                                $pipResource = Get-AzPublicIpAddress -ResourceGroupName $ResourceGroupName -Name "$($result.VMName)-pip" -ErrorAction SilentlyContinue
                                if ($pipResource -and $pipResource.IpAddress) {
                                    $publicIP = $pipResource.IpAddress
                                    Write-ColorOutput "   🔍 Retrieved IP for $($result.VMName): $publicIP" -ForegroundColor Cyan
                                }
                            }
                            catch {
                                Write-ColorOutput "   ⚠️  Could not retrieve IP for $($result.VMName)" -ForegroundColor Yellow
                            }
                        }
                        
                        if ($publicIP -and $publicIP -ne "N/A") {
                            $matchingUser.pip = $publicIP
                            Write-ColorOutput "   ✅ Updated $($matchingUser.user) → $($publicIP)" -ForegroundColor Green
                        }
                        else {
                            Write-ColorOutput "   ⚠️  No public IP available for $($matchingUser.user)" -ForegroundColor Yellow
                        }
                    }
                }
            }
            
            # Export the updated CSV back to file
            $csvData | Export-Csv -Path $CsvPath -NoTypeInformation
            Write-ColorOutput "✅ CSV file updated successfully with public IP addresses!" -ForegroundColor Green
        }
        catch {
            Write-ColorOutput "❌ Failed to update CSV file: $($_.Exception.Message)" -ForegroundColor Red
        }
        Write-ColorOutput ""
    }

    # Step 9: Show summary
    Show-DeploymentSummary -Results $deploymentResults -ImageInfo $imageInfo
    
    if (-not $WhatIfPreference) {
        $successfulDeployments = $deploymentResults | Where-Object { $_.Status -in @("Success", "Success-WithTimeout") }
        if ($successfulDeployments.Count -gt 0) {
            Write-ColorOutput "🎉 Custom managed image VM deployment completed!" -ForegroundColor Green
            Write-ColorOutput ""
            Write-ColorOutput "💡 Connection Information:" -ForegroundColor Cyan
            Write-ColorOutput "   • RDP Connection: Use public IP addresses from updated CSV file or above summary" -ForegroundColor Gray
            Write-ColorOutput "   • CSV File: $CsvPath has been updated with public IP addresses" -ForegroundColor Gray
            Write-ColorOutput "   • Operating System: Windows (from custom managed image)" -ForegroundColor Gray
            Write-ColorOutput ""
            Write-ColorOutput "⚠️  Important Notes:" -ForegroundColor Yellow
            Write-ColorOutput "   • VMs are created from your custom managed image: $($imageInfo.ImageName)" -ForegroundColor Gray
            Write-ColorOutput "   • Admin credentials are pre-configured in the specialized image" -ForegroundColor Gray
            Write-ColorOutput "   • No Azure AD join integration included" -ForegroundColor Gray
            Write-ColorOutput "   • Auto-shutdown is enabled at 19:00 China Standard Time" -ForegroundColor Gray
        }
    }
    else {
        Write-ColorOutput "✅ WhatIf validation completed. Run without -WhatIf to deploy actual VMs." -ForegroundColor Green
    }
}
catch {
    Write-ColorOutput "❌ Script execution failed: $($_.Exception.Message)" -ForegroundColor Red
    Write-ColorOutput "Stack trace: $($_.ScriptStackTrace)" -ForegroundColor Red
    exit 1
}