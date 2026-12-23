# FSLIDAR

Reproducible lidar processing workflow to produce elevation and vegetation
structure metrics from lidar point clouds. This software is written
exclusively in R and aside from lasR, only uses packages from CRAN. The
workflow implements data filtering, lidar collection ingestion, and raster
product generation.

## Limitations

This workflow only oficially supports UTM zone EPSG codes as target CRSs
for products (since target vertical units being in meters is expected by this
workflow)

## Getting Started

There are two ways to use this workflow:

- Method A: WSL
- Method B: R's renv package

The first method is the officially supported route, while the second option was
included for users who lack access to WSL.

### Method A: Using this Workflow via WSL

Download or git clone the code:

```psh
git clone --branch public --single-branch --filter=tree:0 https://github.com/VogelerLab/FS_Batch_Lidar.git
```

To get started, see the `init.ps1` script file.

After you set the variables you need to set in that file, you can run it by
navigating to the code directory in Windows file explorer, right-clicking on
`init.ps1`, and selecting "Run with PowerShell".

If you encounter PowerShell execution policy errors, you can work around that
by opening a terminal in the code directory and running:

```psh
powershell.exe -ExecutionPolicy Bypass -File ./init.ps1
```

### Method B: Using this Workflow via R's `renv` Package

In order to use this version of the code, you *must* be running Windows 11
64-bit and R 4.6.

Download or git clone this specific `renv` branch of code:

```psh
git clone --branch renv --single-branch --filter=tree:0 https://github.com/VogelerLab/FS_Batch_Lidar.git
```

Then, to get started using the renv version of this workflow, see the `init.R`
script file. If you'd like, you can open RSudio via `RStudio-project.Rproj`
and then edit and run `init.ps1` in there.

# Code Flow

```mermaid
flowchart TD
  %% FS_Batch_Lidar Airborne LiDAR Processing Workflow (VogelerLab)

  subgraph S1["Stage 1: Configuration & Inputs"]
    init["<b>User Parameter File</b><br/><code>init.ps1</code>"]
    raw_dem["<b>Raw DEM Tiles</b><br/><code>Input Data (.tif)</code>"]
    raw_las["<b>Raw LiDAR Point Cloud</b><br/><code>Input Data (.las / .laz)</code>"]
  end

  subgraph S2["Stage 2: Orchestrator"]
    workflow["<b>Module Calling Orchestrator</b><br/><code>bin/workflow.R</code>"]
  end

  subgraph S3["Stage 3: Topographic Metrics (DEM)"]
    tifs2vrt["<b>Build DEM Virtual Raster</b><br/><code>bin/tifs2vrt.R</code>"]
    gen_dem["<b>Generate Topographic Metrics</b><br/><code>bin/gen_dem_1od.R</code>"]
    preview1["<b>Generate QA Quick-Look Topo Previews</b><br/><code>bin/preview.R</code>"]
  end

  subgraph S3B["Stage 4: LiDAR Processing (Point Cloud)"]
    catalog_las["<b>Catalog & Index LiDAR Tiles</b><br/><code>bin/catalog_las_dir.R</code>"]
    gen_las["<b>Process Chunks: Metrics & CHM</b><br/><code>bin/gen_las_1od_chunks.R & gen_las_1od.R</code>"]
    preview2["<b>Generate QA Quick-Look LAS Chunk Preview</b><br/><code>bin/preview.R</code>"]
    refine_las["<b>Refine & Filter LiDAR Rasters</b><br/><code>bin/refine_las_1od.R</code>"]
    preview3["<b>Generate QA Quick-Look LAS Mosaic Set 1 of 2 Previews</b><br/><code>bin/preview.R</code>"]
    mosaic_las["<b>Mosaic Study-Area Rasters</b><br/><code>bin/mosaic_las_1od.R</code>"]
    preview4["<b>Generate QA Quick-Look LAS Mosaic Set 2 of 2 Previews</b><br/><code>bin/preview.R</code>"]
  end

  subgraph S4["Stage 5: Standardization & QA"]
    standardize["<b>Standardize CRS, Grid & Naming</b><br/><code>bin/standardize.R</code>"]
  end

  subgraph S5["Stage 6: Final Deliverables"]
    out_topo["<b>Topographic Metrics</b><br/><code>Deliverable - OPR</code>"]
    out_grid["<b>20m Grid Metrics</b><br/><code>Deliverable - 20m Resolution</code>"]
    out_chm["<b>OPR CHM & Hillshades</b><br/><code>Deliverable - OPR</code>"]
  end

  %% Connections
  init --> workflow
  raw_dem --> tifs2vrt
  raw_las --> catalog_las
  workflow --> tifs2vrt
  workflow --> catalog_las
  tifs2vrt --> gen_dem
  tifs2vrt -. "DEM VRT" .-> gen_las
  catalog_las --> gen_las
  gen_las --> mosaic_las
  mosaic_las --> refine_las
  gen_dem --> standardize
  mosaic_las --> standardize
  refine_las --> standardize
  standardize --> out_topo
  standardize --> out_grid
  standardize --> out_chm
  gen_dem --> preview1
  gen_las --> preview2
  mosaic_las --> preview3
  refine_las --> preview4
```
