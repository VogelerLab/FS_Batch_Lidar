#!/usr/bin/env pwsh
# Author: Daniel Rode (daniel.rode@colostate.edu)
# Updated: 21 December 2026


###############################################################################
# WELCOME TO FSLIDAR!
#
# This software workflow processes lidar point clouds into raster products.
#
# Requires WSL system feature to be enabled on Windows 11:
#   wsl --install  # In admin terminal/command prompt
#   *reboot*
#


###############################################################################
# STEP 1: Configure workflow settings
#
# SET THE VARIABLES IN THIS SECTIOIN TO APPROPRIATE VALUES FOR THE LIDAR
# COLLECTION YOU WISH TO PROCESS
#
# NOTE: The pre-filled values are merely examples. Please change them to fit
#       your collection.
#
# NOTE: Path variables accept either absolute or relative paths (both work).
#

# Directory to save output products in
$OUT_DIR = "./export"  # Good default, but feel free to change if you'd like

# Path to directory of source point cloud (.las/.laz) files
$LAS_DIR = "./test_data/las"  # EXAMPLE (change to where your LAS data is)

# Path to directory of source DEM (.tif/.tiff) files
$DEM_DIR = "./test_data/dem"  # EXAMPLE (change to where your DEM TIFF data is)

# Collection name (used in product file names)
$AOI_NAME = "Collection_ABC_2026"  # EXAMPLE (change to fit your data)

# Vertical unit conversion
# NOTE: This workflow, when reprojecting, only changes horizontal units and
#       values. In order to instruct the workflow to convert vertical units
#       (heights and elevation), you must set this variable. Valid options are:
#       - "NONE"
#       - "USFT_TO_M"
#       - "IFT_TO_M"
#       "NONE" instructs the workflow *not* to perform any conversions on
#       vertical units. "USFT_TO_M" indicates that vertical units for the
#       source data are U.S. survey feet and that they should be converted so
#       that products have vertical units in meters. "IFT_TO_M" is similar to
#       "USFT_TO_M", except that it defines source vertical units as
#       international feet.
$VERTICAL_CONVERSION = "USFT_TO_M"  # EXAMPLE (change to fit your data)

# Target CRS EPSG code for products
$OUT_EPSG = 6342  # EXAMPLE (change to fit your data)

# Quality level of the source lidar data
# NOTE: For more information, see
# https://www.usgs.gov/3d-elevation-program/topographic-data-quality-levels-qls
$SRC_QL = 2  # EXAMPLE (change to fit your data)

# Ignore unmatched DEM/point cloud tiles
# NOTE: Set to $true if your data consists of an unequal number of las vs dem
#       tiles and you would still like to process the data anyway.
$IGNORE_ORPHANS = $false

# Maximum parallel workers (0 = automatic)
$MAX_WORKERS = 2


###############################################################################
# STEP 2: Run workflow
#
# DO NOT EDIT ANYTHING BELOW THIS LINE UNLESS YOU KNOW WHAT YOU ARE DOING!
# DO NOT EDIT ANYTHING BELOW THIS LINE UNLESS YOU KNOW WHAT YOU ARE DOING!
# DO NOT EDIT ANYTHING BELOW THIS LINE UNLESS YOU KNOW WHAT YOU ARE DOING!
#

# Don't ignore script errors
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true

# Maximum number of workflow attempts before giving up
$MAX_ATTEMPTS = 8

# Automatically determine code directory from this script's location
$CODE_DIR = $PSScriptRoot

# Create output directory
New-Item -ItemType Directory -Force -Path $OUT_DIR | Out-Null

# Verify input directories exist
foreach ($dir in @($CODE_DIR, $LAS_DIR, $DEM_DIR)) {
    if (!(Test-Path -LiteralPath $dir -PathType Container)) {
        throw "Directory does not exist: $dir"
    }
}

# Setup container arguments
$wslc_args = @(
    "--rm"  # Cleanup container entry once it finishes running
    # "--tty", "--interactive"  # Allow user to send Ctrl+C to container
    "--env=PROJ_NETWORK=ON"  # Tell PROJ to download definitions when needed
    "--env=FSLIDAR_IGNORE_ORPHANS=$($IGNORE_ORPHANS.ToString().ToUpper())"
    "--volume=${CODE_DIR}:/w/code/:ro"  # Map code dir into container
    "--volume=${LAS_DIR}:/w/las/"  # Map LAS data dir into container
    "--volume=${DEM_DIR}:/w/dem/"  # Map DEM data dir into container
    "--volume=${OUT_DIR}:/w/export/"  # Map product export dir into container
    "ghcr.io/vogelerlab/fslidar:v8"  # Container image to use
    "sh", "-c", 'exec 2>&1; exec "$@"', "_"  # Disable PowerShell red text
    "Rscript", "/w/code/bin/workflow.R"  # Call workflow script
    "--max-workers", $MAX_WORKERS.ToString()  # Pass max workers to workflow
    "--vertical-conversion", $VERTICAL_CONVERSION  # Pass z conv to workflow
    "/w/code/"  # Code dir, as seen inside container
    "$AOI_NAME"  # Pass collection name to workflow
    "/w/las/"  # LAS data dir, as seen inside container
    "/w/dem/"  # DEM data dir, as seen inside container
    $SRC_QL.ToString()  # Pass collection quality level to workflow
    $OUT_EPSG.ToString()  # Pass target CRS to workflow
    "/w/export/"  # Out dir, as seen inside container
)

# Print WSLC command that is about to be called
$display_args = $wslc_args | ForEach-Object {
    if ($_ -match '\s') { "'$_'" } else { $_ }
}
Write-Host "Running command: wslc run $($display_args -join ' ')"

# Execute workflow
for ($attempt = 1; $attempt -le $MAX_ATTEMPTS; $attempt++) {
    # Retry several times if workflow crashes

    wslc run @wslc_args |
        Tee-Object -FilePath (Join-Path $OUT_DIR "workflow.log") -Append
    $workflow_exit_code = $LASTEXITCODE

    # Exit retry loop if workflow succeeded
    if ($workflow_exit_code -eq 0) {
        Write-Host "Workflow returned good exit status!"
        break
    }

    # Exit script if maximum attempts reached
    if ($attempt -eq $MAX_ATTEMPTS) {
        Write-Host "workflow.R crashed $MAX_ATTEMPTS times" -ForegroundColor Red
        Write-Host "Try again with fewer workers to reduce system stress"
        exit $workflow_exit_code
    }

    Write-Warning "workflow.R failed with exit code $workflow_exit_code"
    Write-Host "Retrying (attempt $($attempt + 1)/$MAX_ATTEMPTS)..."
}

# Hold terminal open
Write-Host "Press ENTER to exit " -NoNewline
[void][Console]::ReadLine()
