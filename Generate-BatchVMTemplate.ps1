#Requires -Version 5.1

<#
.SYNOPSIS
    Generates batch-vm-image.json from template by populating default values from resources.cfg

.DESCRIPTION
    This script reads configuration variables from resources.cfg and uses batch-vm-image-template.json
    as a template to generate batch-vm-image.json with populated default values.

.PARAMETER ConfigFile
    Path to the configuration file. Defaults to "resources.cfg"

.PARAMETER TemplateFile
    Path to the template file. Defaults to "deployment\batch-vm-image-template.json"

.PARAMETER OutputFile
    Path to the output file. Defaults to "deployment\batch-vm-image.json"

.PARAMETER Force
    Overwrites existing output file without confirmation

.EXAMPLE
    .\Generate-BatchVMTemplate.ps1
    
.EXAMPLE
    .\Generate-BatchVMTemplate.ps1 -ConfigFile "custom.cfg" -Force
#>

[CmdletBinding()]
param(
    [Parameter()]
    [string]$ConfigFile = "resources.cfg",
    
    [Parameter()]
    [string]$TemplateFile = "deployment\batch-vm-image-template.json",
    
    [Parameter()]
    [string]$OutputFile = "deployment\batch-vm-image.json",
    
    [Parameter()]
    [switch]$Force
)

function Read-ConfigFile {
    param([string]$FilePath)
    
    Write-Verbose "Reading configuration from: $FilePath"
    
    if (-not (Test-Path $FilePath)) {
        throw "Configuration file not found: $FilePath"
    }
    
    $config = @{}
    $content = Get-Content $FilePath -ErrorAction Stop
    
    foreach ($line in $content) {
        $line = $line.Trim()
        if ($line -and -not $line.StartsWith('#')) {
            $parts = $line -split '=', 2
            if ($parts.Length -eq 2) {
                $key = $parts[0].Trim()
                $value = $parts[1].Trim()
                $config[$key] = $value
                Write-Verbose "Config: $key = $value"
            }
        }
    }
    
    return $config
}

function Update-TemplateDefaults {
    param(
        [hashtable]$Config,
        [PSCustomObject]$Template
    )
    
    Write-Verbose "Updating template default values..."
    
    # Parameter mapping from config to template parameters
    $parameterMappings = @{
        'location' = 'location'
        'vnet' = 'virtualNetworkId'
        'subnetname' = 'subnetName'
        'networkSecurityGroupName' = 'networkSecurityGroupName'
        'vmimage' = 'imageResourceId'
        'virtualMachineSize' = 'virtualMachineSize'
        'adminUsername' = 'adminUsername'
        'adminPassword' = 'adminPassword'
    }
    
    $updatedCount = 0
    
    foreach ($configKey in $parameterMappings.Keys) {
        $templateParam = $parameterMappings[$configKey]
        
        if ($Config.ContainsKey($configKey) -and $Template.parameters.PSObject.Properties.Name -contains $templateParam) {
            $configValue = $Config[$configKey]
            
            if ($configValue -and $configValue -ne "") {
                $Template.parameters.$templateParam.defaultValue = $configValue
                Write-Host "✓ Set $templateParam = $configValue" -ForegroundColor Green
                $updatedCount++
            } else {
                Write-Warning "Empty value for config key: $configKey"
            }
        } else {
            if (-not $Config.ContainsKey($configKey)) {
                Write-Warning "Config key '$configKey' not found in configuration file"
            }
            if ($Template.parameters.PSObject.Properties.Name -notcontains $templateParam) {
                Write-Warning "Template parameter '$templateParam' not found in template"
            }
        }
    }
    
    Write-Host "Updated $updatedCount parameter default values" -ForegroundColor Cyan
    return $Template
}

function Backup-ExistingFile {
    param([string]$FilePath)
    
    if (Test-Path $FilePath) {
        $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
        $backupPath = "$FilePath.backup.$timestamp"
        Copy-Item $FilePath $backupPath
        Write-Host "Backed up existing file to: $backupPath" -ForegroundColor Yellow
    }
}

function Test-RequiredConfig {
    param([hashtable]$Config)
    
    $requiredKeys = @('location', 'vnet', 'subnetname', 'networkSecurityGroupName', 'vmimage', 'virtualMachineSize', 'adminUsername', 'adminPassword')
    $missingKeys = @()
    
    foreach ($key in $requiredKeys) {
        if (-not $Config.ContainsKey($key) -or [string]::IsNullOrWhiteSpace($Config[$key])) {
            $missingKeys += $key
        }
    }
    
    if ($missingKeys.Count -gt 0) {
        Write-Warning "Missing or empty required configuration keys: $($missingKeys -join ', ')"
        return $false
    }
    
    return $true
}

# Main execution
try {
    Write-Host "=== Batch VM Template Generator ===" -ForegroundColor Cyan
    Write-Host "Config File: $ConfigFile" -ForegroundColor Gray
    Write-Host "Template File: $TemplateFile" -ForegroundColor Gray
    Write-Host "Output File: $OutputFile" -ForegroundColor Gray
    Write-Host ""
    
    # Validate input files
    if (-not (Test-Path $ConfigFile)) {
        throw "Configuration file not found: $ConfigFile"
    }
    
    if (-not (Test-Path $TemplateFile)) {
        throw "Template file not found: $TemplateFile"
    }
    
    # Check if output file exists - no confirmation needed, always overwrite
    if (Test-Path $OutputFile) {
        Write-Host "Output file exists and will be overwritten." -ForegroundColor Yellow
    }
    
    # Read configuration
    $config = Read-ConfigFile -FilePath $ConfigFile
    Write-Host "Loaded $($config.Keys.Count) configuration entries" -ForegroundColor Green
    
    # Validate required configuration
    if (-not (Test-RequiredConfig -Config $config)) {
        throw "Required configuration values are missing. Please check your configuration file."
    }
    
    # Load template
    Write-Host "Loading template file..." -ForegroundColor Gray
    $templateContent = Get-Content $TemplateFile -Raw -ErrorAction Stop
    $template = $templateContent | ConvertFrom-Json -ErrorAction Stop
    
    # Backup existing output file
    if (Test-Path $OutputFile) {
        Backup-ExistingFile -FilePath $OutputFile
    }
    
    # Update template with configuration values
    $updatedTemplate = Update-TemplateDefaults -Config $config -Template $template
    
    # Create output directory if it doesn't exist
    $outputDir = Split-Path $OutputFile -Parent
    if ($outputDir -and -not (Test-Path $outputDir)) {
        New-Item -ItemType Directory -Path $outputDir -Force | Out-Null
        Write-Host "Created output directory: $outputDir" -ForegroundColor Green
    }
    
    # Save the updated template
    $jsonOutput = $updatedTemplate | ConvertTo-Json -Depth 20 -ErrorAction Stop
    Set-Content -Path $OutputFile -Value $jsonOutput -Encoding UTF8 -ErrorAction Stop
    
    Write-Host ""
    Write-Host "✅ Successfully generated: $OutputFile" -ForegroundColor Green
    
    # Display summary
    $outputFileInfo = Get-Item $OutputFile
    Write-Host "File size: $($outputFileInfo.Length) bytes" -ForegroundColor Gray
    Write-Host "Generated at: $($outputFileInfo.LastWriteTime)" -ForegroundColor Gray
    
} catch {
    Write-Error "Failed to generate template: $($_.Exception.Message)"
    Write-Error $_.ScriptStackTrace
    exit 1
}