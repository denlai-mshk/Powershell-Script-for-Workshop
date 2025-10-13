# PowerShell Workshop Automation Scripts

This repository contains two PowerShell scripts designed for workshop environments to automate the creation of Microsoft 365 users and Azure Virtual Machines with a streamlined workflow.

## Overview

The automation consists of four main steps:
1. **Step 1**: Create M365 user accounts with auto-generated passwords
2. **Step 2**: Generate ARM template with populated default values from Azure resource configuration
3. **Step 3**: Deploy Azure VMs using custom managed images, where VM names match the email aliases
4. **Step 4**: Configure RBAC permissions for users and VMs to access Azure AI services

## Scripts Description

### 1. Create-M365UserswithPwd.ps1
**Purpose**: Batch creation of Microsoft 365 user accounts with automatically generated secure passwords.

**Key Features**:
- Generates unique secure passwords for each user (8-32 characters)
- Creates M365 users with configurable naming patterns
- Automatically saves credentials to CSV file (`m365-user-credentials.csv`)
- Adds users to a specified M365 group for organization
- Supports both simple and complex password generation
- Interactive Azure authentication with tenant validation

**Parameters**:
- `TenantDomain` (Required): Your M365 tenant domain (e.g., contoso.onmicrosoft.com)
- `StartingSuffix` (Required): Starting number for username generation (e.g., 1 for user01)
- `NumberOfUsers` (Required): Number of users to create (1-99)
- `FirstNamePrefix` (Required): First name prefix (e.g., "John" creates John01, John02...)
- `LastName` (Required): Last name for all users (e.g., "Player")
- `GroupName` (Required): M365 group name for organizing users
- `PasswordLength` (Optional): Password length (default: 12, range: 8-32)
- `UseComplexPasswords` (Optional): Include special characters in passwords
- `CredentialsCSVPath` (Optional): CSV output file path (default: m365-user-credentials.csv)
- `SkipPasswordChangeOnFirstLogin` (Optional): Skip forced password change requirement

**Total length of FirstNamePrefix + LastName + 00 <= 15**

**Windows computer name cannot be more than 15 characters long*

**Example Usage**:
```powershell
# Basic usage
.\Create-M365UserswithPwd.ps1 -TenantDomain "yourdomain.onmicrosoft.com" -StartingSuffix 1 -NumberOfUsers 10 -FirstNamePrefix "Student" -LastName "Player" -GroupName "workshop_01"

# With complex passwords
.\Create-M365UserswithPwd.ps1 -TenantDomain "yourdomain.onmicrosoft.com" -StartingSuffix 1 -NumberOfUsers 5 -FirstNamePrefix "User" -LastName "Test" -GroupName "training_group" -UseComplexPasswords -PasswordLength 16
```

**Output**:
- Creates M365 user accounts with format: `firstnamelastname###@domain.com`
- Generates `m365-user-credentials.csv` with username and password columns
- Creates or uses existing M365 group for user organization

### 2. Generate-BatchVMTemplate.ps1
**Purpose**: Generates the ARM template with populated default values from Azure resource configuration in resources.cfg file.

**Key Features**:
- Reads configuration variables from `resources.cfg` file
- Uses `batch-vm-image-template.json` as a template
- Generates `batch-vm-image.json` with populated default values from configuration
- Automatically maps configuration values to appropriate template parameters
- Creates backup of existing files before overwriting
- Comprehensive validation and error handling
- Verbose output showing parameter mappings

**Parameters**:
- `ConfigFile` (Optional): Path to configuration file (default: resources.cfg)
- `TemplateFile` (Optional): Path to template file (default: deployment\batch-vm-image-template.json)
- `OutputFile` (Optional): Path to output file (default: deployment\batch-vm-image.json)
- `Force` (Optional): Overwrites existing output file without confirmation

**Configuration Mapping**:
- `location` → `location` parameter
- `vnet` → `virtualNetworkId` parameter
- `subnetname` → `subnetName` parameter
- `networkSecurityGroupName` → `networkSecurityGroupName` parameter
- `vmimage` → `imageResourceId` parameter
- `virtualMachineSize` → `virtualMachineSize` parameter
- `adminUsername` → `adminUsername` parameter
- `adminPassword` → `adminPassword` parameter

**Example Usage**:
```powershell
# Basic usage (uses defaults)
.\Generate-BatchVMTemplate.ps1

# With verbose output to see mappings
.\Generate-BatchVMTemplate.ps1 -Verbose

# Custom config and force overwrite
.\Generate-BatchVMTemplate.ps1 -ConfigFile "custom.cfg" -Force
```

### 3. Deploy-BatchVMfromImage.ps1
**Purpose**: Batch deployment of Azure VMs using a custom managed image, with VM names derived from M365 user email aliases.

**Key Features**:
- Uses custom managed images (specialized/generalized) instead of marketplace images
- VM names are automatically extracted from email addresses (e.g., `dayoff001@domain.com` → VM name: `dayoff001`)
- Built-in local admin account (`vmadmin`) with static password baked into the image
- Automatic resource naming (NIC, Public IP) based on VM name
- Support for WhatIf mode to validate deployments before execution
- Comprehensive error handling and deployment verification

**Parameters**:
- `CsvPath` (Optional): Path to CSV file with user credentials (default: m365-user-credentials.csv)
- `TemplateFile` (Optional): ARM template file path (default: deployment/batch-vm-image-template.json)
- `ResourceGroupName` (Optional): Target Azure resource group (default: rg-openhack)
- `Location` (Optional): Azure region (default: eastasia)
- `ImageResourceId` (Optional): Resource ID of the custom managed image

**Example Usage**:
```powershell
# Basic usage (uses defaults and configured resources.cfg)
.\Deploy-BatchVMfromImage.ps1

# WhatIf mode (validation only)
.\Deploy-BatchVMfromImage.ps1 -WhatIf

# Custom CSV file (still uses resources.cfg for Azure resources)
.\Deploy-BatchVMfromImage.ps1 -CsvPath "custom-users.csv"
```

**VM Configuration**:
- **Operating System**: Windows (from custom managed image)
- **Local Admin Account**: `vmadmin` (password pre-configured in image)
- **Networking**: Each VM gets a public IP address for RDP access
- **Auto-shutdown**: Enabled at 19:00 China Standard Time
- **Storage**: Premium SSD (configurable via ARM template)

### 4. Set-RbacPermissions.ps1
**Purpose**: Configures Role-Based Access Control (RBAC) permissions for workshop users and VMs to access Azure AI services and resources.

**Key Features**:
- Assigns specific RBAC roles to M365 users for Azure AI Foundry, Search, and Storage access
- Configures VM managed identities with appropriate permissions
- Grants users Contributor access to their individual VMs
- Comprehensive validation and error handling with detailed logging
- Support for WhatIf mode to preview permission assignments
- Safe assignment handling (skips existing role assignments)
- Detailed CSV and log file output for audit purposes

**Parameters**:
- `CsvPath` (Optional): Path to CSV file with user credentials (default: m365-user-credentials.csv)
- `ConfigPath` (Optional): Path to configuration file (default: resources.cfg)
- `WhatIf` (Optional): Preview mode - shows what permissions would be assigned without making changes
- `SkipVMRbac` (Optional): Skip VM managed identity role assignments
- `LogPath` (Optional): Path for detailed log file (default: rbac-assignments.log)

**RBAC Assignments**:
**For Users**:
- **Azure AI Search**: Search Index Data Reader, Search Service Contributor, Search Index Data Contributor
- **Azure AI Foundry**: Azure AI User
- **Storage Account**: Storage Blob Data Contributor
- **Individual VM**: Contributor role on their assigned VM

**For VMs (Managed Identity)**:
- **Azure AI Foundry**: Azure AI User role for seamless AI service access

**Example Usage**:
```powershell
# Basic usage (assigns all permissions)
.\Set-RbacPermissions.ps1

# WhatIf mode (preview only)
.\Set-RbacPermissions.ps1 -WhatIf

# Skip VM RBAC assignments
.\Set-RbacPermissions.ps1 -SkipVMRbac

# Custom files with logging
.\Set-RbacPermissions.ps1 -CsvPath "custom-users.csv" -LogPath "my-rbac.log"
```

**Output**:
- Colored console output showing assignment progress and results
- CSV file with detailed assignment results (timestamped filename)
- Optional log file with comprehensive execution details
- Summary report showing success/failure counts

## Workflow

### Complete Workshop Setup Process

**Prerequisites - Prepare Azure Resources**:
Before starting the workshop setup, you need to create the following Azure resources and fill in all variables in `resources.cfg`:

**Required Azure Resources**:
- **Resource Group**: Target resource group for all workshop resources
- **Virtual Network**: VNet with appropriate subnets for VM deployment
- **Network Security Group**: NSG allowing RDP access (port 3389)
- **Custom Managed Image**: Windows VM image with workshop software and `vmadmin` local account
  - 📖 **See [CREATE_VM_IMAGE.md](CREATE_VM_IMAGE.md) for detailed instructions on creating VM images**
  - **Recommendation**: Use specialized images to preserve all user profile settings (VS Code extensions, Python installations, environment variables, desktop settings, etc.)
- **Storage Account**: For boot diagnostics and potential file storage
- **AI Foundry Account**: Azure AI services account for workshop activities
- **AI Search Service**: Azure Cognitive Search service for workshop scenarios

**Configuration File Setup**:
Edit `resources.cfg` with your actual Azure resource IDs and settings:
- `resourcegroup`: Your target resource group name
- `location`: Azure region (e.g., eastasia)
- `vnet`: Full resource ID of your virtual network
- `subnetname`: Subnet name for VM deployment
- `networkSecurityGroupName`: NSG name for VM network interface
- `vmimage`: Full resource ID of your custom managed image
- `virtualMachineSize`: VM size (e.g., Standard_D4s_v3)
- `adminUsername`: Local admin username (should be `vmadmin`)
- `adminPassword`: Local admin password (will be updated by script, just let it be DummyPwd@123)
- `storageaccount`: Full resource ID of storage account
- `aifoundry`: Full resource ID of AI Foundry account
- `aisearch`: Full resource ID of AI Search service

0. **Step 0 - Sign on M365 admin account**:
   ```powershell
   Connect-AzAccount -TenantId "xxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxx" -SubscriptionId "xxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxx"
   ```

1. **Step 1 - Create M365 Users**:
   ```powershell
   .\Create-M365UserswithPwd.ps1 -TenantDomain "yourworkshop.onmicrosoft.com" -StartingSuffix 1 -NumberOfUsers 20 -FirstNamePrefix "ws" -LastName "player" -GroupName "Workshop2024"
   ```

2. **Step 2 - Generate ARM Template with Configuration**:
   ```powershell
   .\Generate-BatchVMTemplate.ps1
   ```
   This script reads your `resources.cfg` file and generates the ARM template (`batch-vm-image.json`) with populated default values from your specific Azure resource configurations.

3. **Step 3 - Deploy VMs**:
   ```powershell
   .\Deploy-BatchVMfromImage.ps1
   ```
   This script uses the generated ARM template (`batch-vm-image.json`) with your configured Azure resources from step 2.

4. **Step 4 - Configure RBAC Permissions**:
   ```powershell
   .\Set-RbacPermissions.ps1
   ```
   This script assigns the necessary RBAC permissions to users and VMs for accessing Azure AI services configured in your `resources.cfg` file.

### Authentication Details

**M365 Users**:
- **Username**: Generated format (e.g., `wsplayer001@domain.com`)
- **Password**: Auto-generated and saved to CSV file
- **First Login**: May require password change (configurable)

**Azure VMs**:
- **RDP Access**: Use public IP addresses provided in deployment summary
- **Local Admin**: `vmadmin` with password from the custom image
- **Domain**: Not domain-joined (local machine accounts only)

## File Structure

```
.
├── Create-M365UserswithPwd.ps1          # Step 1: M365 user creation
├── Generate-BatchVMTemplate.ps1         # Step 2: ARM template generation
├── Deploy-BatchVMfromImage.ps1          # Step 3: Azure VM deployment
├── Set-RbacPermissions.ps1              # Step 4: RBAC permissions assignment
├── resources.cfg                        # Azure resource configuration
├── m365-user-credentials.csv            # Generated user credentials
├── deployment/
│   ├── batch-vm-image-template.json     # ARM template (template file)
│   └── batch-vm-image.json              # Generated ARM template (output)
├── sample.txt                           # Sample/documentation file
└── README.md                            # This file
```

## Prerequisites

### PowerShell Modules
- **Microsoft Graph PowerShell SDK**:
  ```powershell
  Install-Module Microsoft.Graph.Authentication -Force
  Install-Module Microsoft.Graph.Users -Force
  Install-Module Microsoft.Graph.Groups -Force
  ```

- **Azure PowerShell**:
  ```powershell
  Install-Module Az.Accounts -Force
  Install-Module Az.Resources -Force
  Install-Module Az.Compute -Force
  ```

### Azure Requirements
- Azure subscription with Contributor access
- All Azure resources created and configured in `resources.cfg`
- Custom managed image prepared with workshop software and `vmadmin` account
- Network Security Group allowing RDP (port 3389)
- Virtual network with appropriate subnet configuration

### M365 Requirements
- M365 tenant with Global Administrator or User Administrator role
- Sufficient user licenses for the workshop participants

## Security Considerations

### Password Management
- Generated passwords are cryptographically secure
- CSV file contains plaintext passwords - **handle with extreme care**
- Share credentials through secure channels only
- Consider deleting CSV file after credential distribution

### VM Security
- VMs have public IP addresses - ensure proper network security groups
- Local admin passwords are static in the image - rotate regularly
- Auto-shutdown helps prevent unnecessary costs
- Monitor for suspicious activities

### Best Practices
1. **Before Workshop**:
   - Create all required Azure resources and update `resources.cfg`
   - Test the ARM template generation with `.\Generate-BatchVMTemplate.ps1 -Verbose`
   - Test the complete 4-step workflow with 1-2 users
   - Verify custom image has all required software and `vmadmin` account
   - Ensure network connectivity and RDP access
   - Test RBAC permissions with `.\Set-RbacPermissions.ps1 -WhatIf`
   - Prepare secure method for credential distribution

2. **During Workshop**:
   - Monitor VM resource usage
   - Be available for password/access issues
   - Keep the CSV file secure and accessible

3. **After Workshop**:
   - Clean up Azure resources to avoid costs
   - Disable/delete M365 accounts if no longer needed
   - Securely delete credential files
   - Document any issues for future improvements

## Troubleshooting

### Common Issues
**Script error in terminal is expected as usual**
   While you execute .\Deploy-BatchVMfromImage.ps1, you will see this error. No worry, just ignore it and you will see the VM has been deployed eventually, it just takes time for timeout.

   ❌ Deployment error: 12:21:05 - The deployment 'vm-image-deployment-wsplayer01-20251009-121658' failed with error(s). Showing 1 out of 1 error(s).
Status Message: OS Provisioning for VM 'wsplayer01' did not finish in the allotted time. However, the VM guest agent was detected running. This suggests the guest OS has not been properly prepared to be used as a VM image (with CreateOption=FromImage). To resolve this issue, either use the VHD as is with CreateOption=Attach or prepare it properly for use as an image:
 * Instructions for Windows: https://learn.microsoft.com/azure/virtual-machines/windows/prepare-for-upload-vhd-image
 * Instructions for Linux: https://learn.microsoft.com/azure/virtual-machines/linux/create-upload-generic  (Code:OSProvisioningClientError)

**M365 User Creation**:
- **Authentication Failed**: Ensure you have appropriate admin roles
- **Tenant Domain Not Found**: Verify domain spelling and tenant access
- **User Already Exists**: Script will skip existing users automatically
- **Group Creation Failed**: Check permissions and group naming requirements

**ARM Template Generation**:
- **Config File Not Found**: Ensure `resources.cfg` exists and is properly formatted
- **Template File Not Found**: Verify `batch-vm-image-template.json` exists in deployment folder
- **Invalid Resource IDs**: Verify all Azure resource IDs in `resources.cfg` are correct
- **Missing Required Config**: Check that all required configuration keys have values
- **Template Backup Failed**: Check write permissions in deployment folder

**VM Deployment**:
- **Image Not Found**: Verify image resource ID in `resources.cfg` and subscription access
- **Deployment Timeout**: VMs may still be functional despite timeout errors
- **Network Issues**: Check virtual network and subnet configurations in `resources.cfg`
- **Resource Limits**: Verify Azure quotas for VM deployment

**RBAC Permission Assignment**:
- **User Not Found**: Verify M365 users exist in Azure AD (may take time to sync)
- **Insufficient Permissions**: Ensure your account has User Access Administrator or Owner role
- **Resource Access Denied**: Verify resource IDs in `resources.cfg` are correct and accessible
- **VM Managed Identity Missing**: VMs need system-assigned managed identity enabled
- **Role Assignment Failed**: Check Azure RBAC service availability and retry

### Validation Commands

```powershell
# Check M365 connection
Connect-MgGraph -Scopes "User.ReadWrite.All"
Get-MgContext

# Check Azure connection
Connect-AzAccount
Get-AzContext

# Validate custom image
Get-AzImage -ResourceGroupName "rg-openhack" -ImageName "your-image-name"

# Check VM status
Get-AzVM -ResourceGroupName "rg-openhack" -Name "vmname" -Status
```

## Cost Management

- **VM Costs**: Monitor running VMs, auto-shutdown helps reduce costs
- **Storage Costs**: Premium SSD incurs ongoing costs even when VMs are stopped
- **Network Costs**: Public IP addresses have minimal ongoing costs
- **M365 Licenses**: Ensure you have sufficient licenses or use trial accounts

## Support

For issues with these scripts:
1. Check the troubleshooting section above
2. Verify all prerequisites are met
3. Review Azure Activity Log for deployment errors
4. Check PowerShell execution policies and module versions

---

**⚠️ Important**: These scripts are designed for workshop/training environments. Review and test thoroughly before using in production scenarios.