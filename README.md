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

To get started, see the `init.R` script file.
