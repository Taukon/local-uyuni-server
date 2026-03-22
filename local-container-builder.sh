#!/usr/bin/env sh
# Build Uyuni container images locally using podman.
#
# This script:
#   1. Creates root.tar.gz from containers/<name>/root/ (if the directory exists)
#   2. Optionally patches the Dockerfile with public OBS/openSUSE repos (--local-repos)
#   3. Builds images with podman (--build)
#   4. Saves built images as .tar files
#
# Examples:
#   ./local_container_builder.sh --containers server-image
#   ./local_container_builder.sh --all --build --local-repos --tag test
#   ./local_container_builder.sh --server --build --local-repos --out-dir ./artifacts
#   ./local_container_builder.sh --containers server-image --build --tag test --local-repos --out-dir ./artifacts 
#   ./local_container_builder.sh --containers server-postgresql-image --build --tag test --local-repos --out-dir ./artifacts

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
DEFAULT_REPO_ROOT=$(cd "$SCRIPT_DIR/../uyuni" && pwd)

usage() {
  cat <<EOF
Usage: $0 [--containers NAME[,NAME...] | --all | --server | --proxy] [OPTIONS]

Build Uyuni container images locally with podman.
Creates root.tar.gz from containers/<name>/root/ directories and optionally
builds container images using public OBS/openSUSE repositories.

Target selection (mutually exclusive):
  --containers    Comma-separated list of container directory names to process
  --all           Process all containers (directories containing a Dockerfile)
  --server        Process only server-* containers
  --proxy         Process only proxy-* containers

Build options:
  --build         Build images with podman and save as .tar
  --local-repos   Inject public Uyuni/openSUSE zypper repos into the Dockerfile
                  so that podman build can resolve all dependencies without
                  SCC/SUSE subscriptions (patched Dockerfile is saved for review)
  --build-arg     Pass additional --build-arg to podman build (repeatable)
  --tag TAG       Image version tag (default: latest)
                  Image name is auto-generated as local/<container-name>:<TAG>

Path options:
  --repo-root DIR Path to the Uyuni repository root
                  (default: auto-detected as parent of this script's directory)
  --out-dir DIR   Output directory for generated tarballs, image tars, and
                  patched Dockerfiles (default: current working directory)

General:
  -h, --help      Show this help
EOF
  exit 1
}

CONTAINERS_ARG=""
OUT_DIR=""
REPO_ROOT=""

BUILD=0
BUILD_ARGS=""
TAG=""
LOCAL_REPOS=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --containers)
      shift
      if [ $# -eq 0 ]; then
        echo "--containers requires an argument" >&2
        usage
      fi
      CONTAINERS_ARG="$1"
      shift
      ;;
    --all)
      CONTAINERS_ARG=all
      shift
      ;;
    --server)
      CONTAINERS_ARG=server
      shift
      ;;
    --proxy)
      CONTAINERS_ARG=proxy
      shift
      ;;
    --repo-root)
      shift
      if [ $# -eq 0 ]; then
        echo "--repo-root requires an argument" >&2
        usage
      fi
      REPO_ROOT="$1"
      shift
      ;;
    --out-dir)
      shift
      if [ $# -eq 0 ]; then
        echo "--out-dir requires an argument" >&2
        usage
      fi
      OUT_DIR="$1"
      shift
      ;;
    --build)
      BUILD=1
      shift
      ;;
    --local-repos)
      LOCAL_REPOS=1
      shift
      ;;
    --build-arg)
      shift
      if [ $# -eq 0 ]; then
        echo "--build-arg requires an argument" >&2
        usage
      fi
      BUILD_ARGS="$BUILD_ARGS --build-arg $1"
      shift
      ;;
    --tag)
      shift
      if [ $# -eq 0 ]; then
        echo "--tag requires an argument" >&2
        usage
      fi
      TAG="$1"
      shift
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "Unknown arg: $1" >&2
      usage
      ;;
  esac
done

# ---------------------------------------------------------------------------
# Resolve paths after argument parsing
# ---------------------------------------------------------------------------
if [ -z "$REPO_ROOT" ]; then
  REPO_ROOT="$DEFAULT_REPO_ROOT"
fi
CONTAINERS_DIR="$REPO_ROOT/containers"

# Output directory: --out-dir if specified, otherwise the current working directory
if [ -n "$OUT_DIR" ]; then
  EFFECTIVE_OUT="$OUT_DIR"
else
  EFFECTIVE_OUT="$PWD"
fi
mkdir -p "$EFFECTIVE_OUT"

# ---------------------------------------------------------------------------
# generate_patched_dockerfile <original> <output>
#
# Produces a patched copy of a container Dockerfile suitable for fully local
# builds (no SCC/SUSE subscription required).  The following transformations
# are applied:
#
#   1. Insert zypper addrepo commands after the first FROM line to add all
#      public Uyuni/openSUSE OBS repositories.  Works for both single-stage
#      and multi-stage Dockerfiles.
#   2. Comment out "rpm -e container-suseconnect" — the BCI zypper plugin is
#      not functional when building outside a registered SLES host and can be
#      safely skipped since we inject public repos instead.
#   3. Replace "zypper ref" with "zypper ref --force" to prevent stale
#      metadata from earlier layers or cached builds.
#   4. Set ZYPP_MEDIA_CURL_RETRIES=3 to tolerate transient OBS mirror issues.
#   5. Fix "rpm2cpio postgresql18-contrib.rpm" to use a glob pattern because
#      zypper's download cache stores the full NEVRA filename
#      (server-postgresql-image).
#   6. Convert exact RPM name patterns in find commands (e.g. -name salt.rpm)
#      to version-glob patterns (-name 'salt-[0-9]*.rpm') because zypper's
#      download cache uses full NVR filenames (server-saline-image).
# ---------------------------------------------------------------------------
generate_patched_dockerfile() {
  _src="$1"
  _dst="$2"

  cat > "$_dst.repos" <<'REPOBLOCK'
# --- local-repos: add public Uyuni / openSUSE repositories ---
RUN zypper -n rr -a || true && \
    zypper addrepo --no-gpgcheck --refresh https://download.opensuse.org/repositories/systemsmanagement:/Uyuni:/Master/openSUSE_Leap_15.6/ uyuni-master && \
    zypper addrepo --no-gpgcheck --refresh https://download.opensuse.org/repositories/systemsmanagement:/Uyuni:/Master:/jakarta/openSUSE_Leap_15.6/ uyuni-jakarta && \
    zypper addrepo --no-gpgcheck --refresh https://download.opensuse.org/repositories/systemsmanagement:/Uyuni:/Master:/Other/openSUSE_Leap_15.6/ uyuni-other && \
    zypper addrepo --no-gpgcheck --refresh http://download.opensuse.org/distribution/leap/15.6/repo/oss/ leap-oss && \
    zypper addrepo --no-gpgcheck --refresh http://download.opensuse.org/update/leap/15.6/oss/ leap-updates && \
    zypper addrepo --no-gpgcheck --refresh http://download.opensuse.org/update/leap/15.6/backports/ leap-backports-update && \
    zypper addrepo --no-gpgcheck --refresh http://download.opensuse.org/update/leap/15.6/sle/ leap-sle-update && \
    zypper addrepo --no-gpgcheck --refresh http://download.opensuse.org/repositories/openSUSE:/Backports:/SLE-15-SP6/standard/ backports && \
    zypper addrepo --no-gpgcheck --refresh http://download.opensuse.org/repositories/systemsmanagement:/Uyuni:/Stable:/SLE15-Uyuni-Client-Tools/SLE_15/ uyuni-client-tools && \
    zypper addrepo --no-gpgcheck --refresh http://download.opensuse.org/repositories/systemsmanagement:/Uyuni:/Utils/SLE_15_SP6/ uyuni-utils && \
    zypper addrepo --no-gpgcheck --refresh https://download.opensuse.org/repositories/server:/database:/postgresql/15.6/ server-db-postgresql && \
    zypper addrepo --no-gpgcheck --refresh https://download.opensuse.org/repositories/network:/ha-clustering:/sap-deployments:/devel/15.5/ sap-formulas && \
    zypper addrepo --no-gpgcheck --refresh --priority 200 https://download.opensuse.org/repositories/Java:/packages/SLE_15_SP6/ java-packages && \
    zypper --gpg-auto-import-keys ref || true
# --- end local-repos ---
REPOBLOCK

  # Apply all transformations (see function header comment for details)
  awk -v repofile="$_dst.repos" '
    { print }
    /^FROM / && !injected {
      injected = 1
      while ((getline line < repofile) > 0) print line
    }
  ' "$_src" \
    | sed 's/rpm -e container-suseconnect &&/# rpm -e container-suseconnect (skipped for local build) \&\&/' \
    | sed 's/zypper ref &&/ZYPP_MEDIA_CURL_RETRIES=3 zypper ref --force \&\&/' \
    | sed 's/rpm2cpio postgresql18-contrib\.rpm/rpm2cpio postgresql18-contrib*.rpm/' \
    | sed "s/-name \([a-zA-Z0-9_-]*[a-zA-Z0-9]\)\.rpm/-name '\1-[0-9]*.rpm'/g" \
    > "$_dst"

  rm -f "$_dst.repos"
  echo "Generated patched Dockerfile: $_dst"
}

if [ -z "$CONTAINERS_ARG" ]; then
  echo "Either --containers, --all, --server, or --proxy must be provided" >&2
  usage
fi

case "$CONTAINERS_ARG" in
  all|server|proxy)
    # collect dirs under containers that contain a Dockerfile, filtered by prefix
    CONTAINERS=""
    for d in "$CONTAINERS_DIR"/*; do
      if [ -d "$d" ] && [ -f "$d/Dockerfile" ]; then
        _bname=$(basename "$d")
        case "$CONTAINERS_ARG" in
          all)    CONTAINERS="$CONTAINERS$_bname " ;;
          server) case "$_bname" in server-*) CONTAINERS="$CONTAINERS$_bname " ;; esac ;;
          proxy)  case "$_bname" in proxy-*)  CONTAINERS="$CONTAINERS$_bname " ;; esac ;;
        esac
      fi
    done
    ;;
  *)
    # split comma-separated list
    CONTAINERS=""
    IFS=','
    for name in $CONTAINERS_ARG; do
      # trim whitespace
      name=$(echo "$name" | awk '{$1=$1;print}')
      [ -n "$name" ] && CONTAINERS="$CONTAINERS$name "
    done
    unset IFS
    ;;
esac

if [ -z "$CONTAINERS" ]; then
  echo "No containers found to process" >&2
  exit 2
fi

for name in $CONTAINERS; do
  cdir="$CONTAINERS_DIR/$name"
  rootdir="$cdir/root"

  # Strip "-image" suffix for output filenames and image tags
  # e.g. server-image -> server, proxy-httpd-image -> proxy-httpd
  out_name=$(echo "$name" | sed 's/-image$//')

  if [ ! -d "$cdir" ]; then
    echo "Skipping '$name': container directory not found: $cdir" >&2
    continue
  fi
  if [ ! -f "$cdir/Dockerfile" ]; then
    echo "Skipping '$name': Dockerfile not found in $cdir" >&2
    continue
  fi

  # Create root.tar.gz if root/ directory exists; skip tar creation otherwise.
  if [ -d "$rootdir" ]; then
    if [ "$BUILD" -eq 1 ]; then
      # When building, root.tar.gz must live inside the build context ($cdir)
      # so that the Dockerfile's ADD instruction can reference it.
      dest="$cdir/root.tar.gz"
    else
      # When not building, place the tarball directly in the output directory.
      dest="$EFFECTIVE_OUT/${out_name}.root.tar.gz"
    fi

    echo "Creating $dest from $rootdir"
    tar cf "$dest" --gzip --owner=root --group=root --sort=name --format=posix --mtime=@0 -C "$rootdir" .
    if [ $? -eq 0 ]; then
      echo "Created: $dest"
    else
      echo "Failed to create tar for $out_name" >&2
    fi

    # When building, also copy the tarball to the output directory for reference.
    if [ "$BUILD" -eq 1 ]; then
      cp "$cdir/root.tar.gz" "$EFFECTIVE_OUT/${out_name}.root.tar.gz"
      echo "Copied tarball to: $EFFECTIVE_OUT/${out_name}.root.tar.gz"
    fi
  else
    echo "Info: '$name' has no root/ directory, skipping tar creation"
  fi
  
  # --- Build image with podman ---
  if [ "$BUILD" -eq 1 ]; then
    if ! command -v podman >/dev/null 2>&1; then
      echo "podman not found; cannot build" >&2
      exit 1
    fi

    # Image tag: uyuni-local/<container-name>:<TAG>  (default TAG is "latest")
    if [ -z "$TAG" ]; then
      img_tag="uyuni-local/${out_name}:latest"
    else
      img_tag="uyuni-local/${out_name}:${TAG}"
    fi

    # Patch the Dockerfile for local builds if requested
    dockerfile="$cdir/Dockerfile"
    patched_dockerfile=""
    if [ "$LOCAL_REPOS" -eq 1 ]; then
      patched_dockerfile="$cdir/Dockerfile.local-build"
      generate_patched_dockerfile "$cdir/Dockerfile" "$patched_dockerfile"
      dockerfile="$patched_dockerfile"
    fi

    echo "Building image $img_tag from $cdir"
    eval podman build --format docker -f "$dockerfile" $BUILD_ARGS -t "$img_tag" "$cdir"
    if [ $? -ne 0 ]; then
      echo "podman build failed for $out_name" >&2
      # Save patched Dockerfile to output directory even on failure (useful for debugging)
      if [ -n "$patched_dockerfile" ] && [ -f "$patched_dockerfile" ]; then
        cp "$patched_dockerfile" "$EFFECTIVE_OUT/${out_name}.Dockerfile.local-build"
        echo "Patched Dockerfile saved to: $EFFECTIVE_OUT/${out_name}.Dockerfile.local-build"
        rm -f "$patched_dockerfile"
      fi
      continue
    fi

    # Save patched Dockerfile to output directory for review, then remove
    # the temporary copy from the build context directory.
    if [ -n "$patched_dockerfile" ] && [ -f "$patched_dockerfile" ]; then
      cp "$patched_dockerfile" "$EFFECTIVE_OUT/${out_name}.Dockerfile.local-build"
      echo "Patched Dockerfile saved to: $EFFECTIVE_OUT/${out_name}.Dockerfile.local-build"
      rm -f "$patched_dockerfile"
    fi

    # Save built image as a .tar archive
    save_dest="$EFFECTIVE_OUT/${out_name}.tar"
    echo "Saving image to $save_dest"
    rm -f "$save_dest"
    podman save -o "$save_dest" "$img_tag"
    if [ $? -eq 0 ]; then
      echo "Saved image: $save_dest"
    else
      echo "Failed to save image for $out_name" >&2
    fi
  fi
done

exit 0
