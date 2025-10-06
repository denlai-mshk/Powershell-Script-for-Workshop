# M365 User Creation Script

A PowerShell script that connects to Microsoft 365 and creates bulk users with intuitive naming convention (firstnamelastname000@domain.com). Perfect for workshops, training sessions, employee onboarding, or any scenario requiring multiple test users.

## Features

- ✅ **Intuitive Naming Convention**: Usernames created as firstnamelastname000@domain.com
- ✅ **Flexible User Numbering**: Start from any number and create any quantity of users
- ✅ **Interactive Authentication**: Secure login with admin credentials
- ✅ **Flexible Group Management**: Creates and assigns users to a customizable Security group for reliable user organization
- ✅ **Duplicate Prevention**: Skips existing users to allow safe re-running
- ✅ **Comprehensive Reporting**: Detailed summary of created users and next steps
- ✅ **Password Management**: Sets temporary passwords with forced change on first login

## Where to Find Your Groups

After running the script, you can find the created Security groups in:

**M365 Admin Center:**
1. Go to **Teams & groups**
2. Click **Active teams & groups** 
3. Select the **Security groups** tab
4. Look for your group name (e.g., "workshop_01")

**Azure AD/Entra ID Admin Center:**
1. Go to **Groups** → **All groups**
2. Search for your group name

## Prerequisites

### Required Permissions
Your Microsoft 365 account must have the following permissions:
- `User.ReadWrite.All`
- `Group.ReadWrite.All` 
- `Directory.ReadWrite.All`

### Required PowerShell Modules
The script will automatically install these modules if missing:
- `Microsoft.Graph.Authentication`
- `Microsoft.Graph.Users`
- `Microsoft.Graph.Groups`

## Parameters

| Parameter | Type | Default | Required | Description |
|-----------|------|---------|----------|-------------|
| `TenantDomain` | String | - | ✅ Yes | Your Microsoft 365 tenant domain (e.g., contoso.onmicrosoft.com) |
| `DefaultPassword` | String | "TempPassword123!" | ❌ No | Temporary password for new users (must meet complexity requirements) |
| `StartingSuffix` | Integer | 1 | ❌ No | Starting number for user suffixes (1-999) |
| `NumberOfUsers` | Integer | 10 | ❌ No | Number of users to create (1-100) |
| `FirstNamePrefix` | String | "John" | ❌ No | First name prefix for display names and username creation |
| `LastName` | String | "player" | ❌ No | Last name/surname for all users and username creation |
| `GroupName` | String | "workshop_01" | ❌ No | Security group name for organizing users |

## Usage Examples

### Basic Usage (Default Settings)
Creates 10 users: johnplayer001@domain.com through johnplayer010@domain.com with display names "John001 player" through "John010 player"
```powershell
.\Create-M365Users.ps1 -TenantDomain "yourdomain.onmicrosoft.com"
```

### Custom Student Accounts
Creates student accounts with proper names in a custom group:
```powershell
.\Create-M365Users.ps1 -TenantDomain "yourdomain.onmicrosoft.com" -FirstNamePrefix "John" -LastName "Smith" -GroupName "students_2024"
```
**Result**: johnsmith001@domain.com with display name "John001 Smith" added to "students_2024" group

### Employee Training Accounts
Creates 5 employee accounts starting from number 100 in a training group:
```powershell
.\Create-M365Users.ps1 -TenantDomain "yourdomain.onmicrosoft.com" -FirstNamePrefix "User" -LastName "Test" -StartingSuffix 100 -NumberOfUsers 5 -GroupName "training_batch1"
```
**Result**: usertest100@domain.com through usertest104@domain.com with display names "User100 Test" through "User104 Test" in "training_batch1" group

### Workshop Participants
Creates 15 workshop participants starting from number 20 in a custom workshop group:
```powershell
.\Create-M365Users.ps1 -TenantDomain "yourdomain.onmicrosoft.com" -FirstNamePrefix "Workshop" -LastName "Attendee" -StartingSuffix 20 -NumberOfUsers 15 -GroupName "workshop_october_2024"
```
**Result**: workshopattendee020@domain.com through workshopattendee034@domain.com with display names "Workshop020 Attendee" through "Workshop034 Attendee" in "workshop_october_2024" group

### Custom Password
Set a custom temporary password:
```powershell
.\Create-M365Users.ps1 -TenantDomain "yourdomain.onmicrosoft.com" -DefaultPassword "CustomPass123!"
```

## Naming Convention Examples

| FirstNamePrefix | LastName | Username Result | Display Name Result |
|-----------------|----------|-----------------|---------------------|
| "John" | "Smith" | johnsmith001@domain.com | "John001 Smith" |
| "User" | "Test" | usertest001@domain.com | "User001 Test" |
| "Participant" | "Workshop" | participantworkshop001@domain.com | "Participant001 Workshop" |
| "Demo" | "User" | demouser001@domain.com | "Demo001 User" |

## What the Script Does

1. **Validates Parameters**: Checks all input parameters and displays what will be created
2. **Installs Dependencies**: Automatically installs required PowerShell modules
3. **Authenticates**: Prompts for interactive login with admin credentials
4. **Verifies Tenant**: Confirms connection to the correct Microsoft 365 tenant
5. **Creates Group**: Creates or finds the specified security group (default: "workshop_01")
6. **Creates Users**: Generates users with the specified naming convention
7. **Sets Passwords**: Assigns temporary passwords with forced change on first login
8. **Assigns Groups**: Adds all users to the specified group
9. **Generates Report**: Provides detailed summary of created resources

## Sample Output

```
Starting M365 User Creation Script...
Tenant Domain: yourdomain.onmicrosoft.com
Default Password: TempPassword123!
Starting Suffix: 1
Number of Users: 3
First Name Prefix: John
Last Name: Smith
Group Name: students_2024
Username Format: johnsmith###@domain

Successfully connected to tenant: 12345678-1234-1234-1234-123456789abc
Connected as: admin@yourdomain.onmicrosoft.com
Creating new group: students_2024
Successfully created group 'students_2024' with ID: abcd1234-...

Creating 3 users starting from suffix 1
Creating user: johnsmith001@yourdomain.onmicrosoft.com
Successfully created user: johnsmith001@yourdomain.onmicrosoft.com
Added johnsmith001@yourdomain.onmicrosoft.com to group students_2024

================================================================================
USER CREATION SUMMARY REPORT
================================================================================

Group Information:
Group Name: students_2024
Group ID: abcd1234-5678-9012-3456-789012345678

Created Users:
Total Users: 3
Default Password: TempPassword123!
Force Change Password: Yes (on first login)

User Details:
- John001 Smith (johnsmith001@yourdomain.onmicrosoft.com)
- John002 Smith (johnsmith002@yourdomain.onmicrosoft.com)
- John003 Smith (johnsmith003@yourdomain.onmicrosoft.com)

Next Steps:
1. Users will need to change their password on first login
2. Verify users can access their accounts
3. Configure any additional permissions as needed
4. Share login credentials securely with workshop participants
```

## Security Considerations

- **Temporary Passwords**: All users are created with temporary passwords that must be changed on first login
- **Password Complexity**: Default password meets Microsoft 365 complexity requirements
- **Secure Authentication**: Uses interactive browser-based authentication with MFA support
- **Least Privilege**: Only requests necessary Graph API permissions
- **Audit Trail**: All actions are logged in Microsoft 365 audit logs

## Troubleshooting

### Common Issues

**Authentication Failed**
- Ensure your account has the required admin permissions
- Check that you're signing in to the correct tenant
- Verify MFA is properly configured

**Module Installation Errors**
- Run PowerShell as Administrator
- Update PowerShell to latest version: `winget install Microsoft.PowerShell`
- Manually install modules: `Install-Module Microsoft.Graph -Force`

**User Creation Failures**
- Verify your account has User.ReadWrite.All permissions
- Check that the domain is properly verified in Microsoft 365
- Ensure password meets tenant password policy requirements

**Permission Errors**
- Contact your Microsoft 365 Global Administrator
- Request Global Administrator or User Administrator role
- Verify tenant allows user creation

### Getting Help

1. Run the script with `-Verbose` parameter for detailed logging
2. Check the Microsoft 365 Admin Center for user creation status
3. Review Azure AD audit logs for detailed error information
4. Ensure all prerequisite modules are properly installed

## License

This script is provided as-is for educational and administrative purposes. Please ensure compliance with your organization's security policies before use.

## Version History

- **v3.0**: Simplified naming convention - usernames now created as firstnamelastname000@domain.com
- **v2.0**: Added full naming customization (UsernamePrefix, FirstNamePrefix, LastName)
- **v1.1**: Added StartingSuffix and NumberOfUsers parameters
- **v1.0**: Initial release with basic user creation functionality