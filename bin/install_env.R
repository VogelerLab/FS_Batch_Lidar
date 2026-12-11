#!/usr/bin/env Rscript
# Author: Daniel Rode


# Setup environment for running workflow in (install renv and workflow package
# dependencies) on Windows 11 (64-bit).


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Configure R
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Set warning messages to display
options(warn=1)

# Print each code line as it get's executed
options(echo=FALSE)


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Text printed when user calls this script without proper parameters
HELP_TEXT = "Usage: this.R R_LOCKFILE_PATH ENV_INSTALL_DIR\n"


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Parse command line arguments
args = commandArgs(trailingOnly=TRUE)
pos_args = args

if (length(pos_args) != 2) {
    cat(HELP_TEXT)
    quit(status=1)
}

r_env_lockfile_path = file.path(pos_args[1]) |> normalizePath()
env_install_dir = file.path(pos_args[2]) |> normalizePath()

cat("Args: ")
dput(args)

for (p in c(r_env_lockfile_path)) {
    if (! file.exists(p)) stop("Path does not exist: ", p)
}

# Ensure target env directory exists
dir.create(env_install_dir, showWarnings=FALSE, recursive=TRUE)

# Ensure package management utilities are installed
if (!requireNamespace("pak", quietly=TRUE)) {
    message("Installing 'pak'...")

    # Determine user R library directory path
    user_lib = Sys.getenv("R_LIBS_USER")
    if (!dir.exists(user_lib)) {
        dir.create(user_lib, showWarnings=FALSE, recursive=TRUE)
    }

    # Ensure the user library is at the top of R's search path
    .libPaths(c(user_lib, .libPaths()))

    # Install 'pak' into the user library
    install.packages(
        "pak",
        lib=user_lib,
        repos="https://cloud.r-project.org"
    )
}

pkgs = c(
    'pkgbuild',
    'installr',
    'renv'
)
pak::pkg_install(pkgs, upgrade=FALSE, ask=FALSE)

# Ensure Rtools is installed (for building packages from source)
system2(c(
    'winget',
    'install',
    '--id', 'RProject.Rtools',
    '--exact',
    '--no-upgrade',
    '--silent',
    '--disable-interactivity',
    '--accept-package-agreements',
    '--accept-source-agreements'
))

# Initialize renv environment
renv::init(project=env_install_dir, bare=TRUE, restart=FALSE)

# Install package versions defined in lockfile
r_lidar_runiverse_repo = "https://r-lidar.r-universe.dev"
renv::restore(
    project=env_install_dir,
    lockfile=r_env_lockfile_path,
    prompt=FALSE,
    strict=FALSE,
    transactional=TRUE,
    rebuild=FALSE,
    retry=TRUE,
    repos=c(
        # lidRmetrics="github::ptompalski/lidRmetrics",
        # lidR=r_lidar_runiverse_repo,
        lasR=r_lidar_runiverse_repo,
        # CRAN="https://packagemanager.posit.co/cran/2026-07-01"
        CRAN="https://cran.r-project.org"
    )
)
