# author: Daniel Rode
# dependencies:
#   Podman 5.8.2


# Container definition for this repository's workflow.


# https://docs.docker.com/reference/dockerfile/


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Build R libraries
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Image used as base by all future stages

FROM docker.io/alpine:edge AS base0

LABEL Author="Daniel Rode"

# Install Alpine Linux packages
RUN apk add --no-cache \
    gdal \
    R \
    proj-util \
    udunits \
;

FROM base0 as build
WORKDIR /root

# Install Alpine Linux packages for building R libraries
RUN apk add --no-cache \
    abseil-cpp-dev \
    boost-dev \
    cmake \
    fontconfig-dev \
    fribidi-dev \
    g++ \
    gdal-dev \
    geos-dev \
    harfbuzz-dev \
    libgit2-dev \
    libuv-dev \
    libxml2-dev \
    linux-headers \
    make \
    proj-dev \
    R-dev \
    R-doc \
    udunits-dev \
;

# Install lidR, lasR and other R packages
RUN Rscript -e 'install.packages("pak", repo="https://cran.rstudio.com")'

COPY <<'EOF' /bin/rinstall
#!/usr/bin/env Rscript
loadNamespace("pak")

args = commandArgs(trailingOnly=TRUE)

# Do not automatically install system package dependencies
# NOTE: Pak will still say that it is going to install system packages, but
# it will still skip the command call anyway.
options(pak.sysreqs=FALSE)

# Install package
pak::pkg_install(args, lib='/usr/local/rlib')
EOF
RUN chmod +x /bin/rinstall
RUN mkdir -p /usr/local/rlib

ENV R_LIBS_USER=/usr/local/rlib

RUN rinstall geometry      # Needed by terra::crop
RUN rinstall ps            # Future package dependency
RUN rinstall mirai         # Needed to support parallel processing
RUN rinstall future.mirai
RUN rinstall processx      # Needed to support parallel processing
RUN rinstall tibble        # Needed by SF for loading certain vector formats
RUN rinstall terra         # Needed for handling rasters
RUN rinstall rjson         # Needed for loading LAS catalog RDS objects
RUN rinstall r-lidar/rlas r-lidar/lidR

# Install lasR
RUN rinstall r-lidar/lasR

# Install lidRmetrics
RUN rinstall github::ptompalski/lidRmetrics

# Make sure all system dependencies are installed
RUN Rscript -e '\
    deps = pak::sysreqs_check_installed(); \
    if (any(!deps$installed)) stop(deps); \
'


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Compile final container
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

FROM base0

# Install Alpine Linux packages needed for workflow runtime
RUN apk add --no-cache \
    abseil-cpp-flags-parse \
    abseil-cpp-log-internal-check-op \
    abseil-cpp-log-internal-message \
    gdal-tools \
    parallel \
;

# Install built dependencies
COPY --from=build /usr/local/rlib /usr/local/rlib
ENV R_LIBS_USER=/usr/local/rlib

# Declare container image version
LABEL VERSION=8
