# Creating a VM Image

## Background

This document describes the process for creating a generalized VM image using Sysprep. However, there are important considerations to keep in mind.

### ⚠️ Important Notes

**Generalized VM Image Limitations:**
- When you generalize a VM image, the baked-in admin credentials (username and password) will be removed
- You'll need to reassign credentials through the OS Profile when creating VMs from this image
- **All customizations will be lost**, including:
  - Visual Studio Code extensions
  - Python installations
  - Environment variables (e.g., PATH)
  - Windows desktop settings
  - User preferences

### Recommended Approach

**Use Specialized VM Images Instead:**
- Specialized images preserve the local admin user and password
- All user settings and customizations remain intact
- Password changes can be performed individually using M365 CLI after deployment
- Note: Password changes via CLI take approximately 5 minutes per VM

---

## Steps to Create a Generalized VM Image

### Step 1: Run Sysprep

Open **Command Prompt** and run the following commands:

```cmd
cd %windir%\System32\Sysprep
sysprep.exe /oobe /generalize /shutdown
```

### Step 2: Troubleshooting (If Sysprep Fails)

If Sysprep encounters errors, follow these steps:

1. **Check the error log:**
   ```cmd
   notepad C:\Windows\System32\Sysprep\Panther\setuperr.log
   ```

2. **Remove problematic Ink packages** using PowerShell:
   ```powershell
   Get-AppxPackage -Name Microsoft.Ink.Handwriting.en-US.1.0 | Remove-AppxPackage
   Get-AppxPackage -Name Microsoft.Ink.Handwriting.Main.en-US.1.0.1 | Remove-AppxPackage
   ```

### Step 3: Retry Sysprep

After removing the problematic packages, run Sysprep again:

```cmd
sysprep.exe /oobe /generalize /shutdown
```

---

## Summary

- **Generalized images** require credential reassignment and lose all customizations
- **Specialized images** (recommended) preserve settings but require individual password management
- Use Sysprep with the `/oobe /generalize /shutdown` flags to create a generalized image
- Check logs and remove conflicting packages if Sysprep fails