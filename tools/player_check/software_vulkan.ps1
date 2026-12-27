# Gives a Windows machine without a GPU a Vulkan driver that runs on the processor.
# For CI only: it installs the Vulkan loader and registers Mesa's lavapipe for everyone.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = "$env:RUNNER_TEMP\software-vulkan"
New-Item -ItemType Directory -Force $root | Out-Null

function Get-Checked($url, $file, $sha) {
  Invoke-WebRequest $url -OutFile $file -MaximumRetryCount 4 -RetryIntervalSec 5
  $found = (Get-FileHash $file -Algorithm SHA256).Hash
  if ($found -ne $sha) { throw "$file has SHA-256 $found, expected $sha" }
}

# The checksums LunarG and GitHub publish for these files.
Get-Checked 'https://sdk.lunarg.com/sdk/download/1.4.370.0/windows/VulkanRT-X64-1.4.370.0-Components.zip' "$root\loader.zip" 'c6da9e9a9cd77302e93fa4d1c5e1bbe7587abad80108d5dbebebe0d9ee9dd82f'
Get-Checked 'https://github.com/pal1000/mesa-dist-win/releases/download/26.3.3/mesa3d-26.3.3-release-msvc.7z' "$root\mesa.7z" '13e1eac06eae95235d9fc539479e76249aae620073db2a9f3724c25a4d92f48c'
Expand-Archive "$root\loader.zip" $root -Force
7z x "$root\mesa.7z" "-o$root\mesa" -y | Out-Null
$loader = (Resolve-Path "$root\VulkanRT*\x64").Path
Copy-Item "$loader\vulkan-1.dll" "$env:SystemRoot\System32\" -Force
# The loader ignores VK_DRIVER_FILES for administrators, which CI jobs are.
$key = 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers'
New-Item $key -Force | Out-Null
New-ItemProperty $key -Name "$root\mesa\x64\lvp_icd.x86_64.json" -Value 0 -PropertyType DWord -Force | Out-Null
& "$loader\vulkaninfo.exe" --summary | Select-String 'deviceName|driverInfo|apiVersion|GPU'
