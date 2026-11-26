#!/bin/bash
set -e

# Anchor working directory to project root (one level up from scripts/)
cd "$(dirname "$0")/.."

echo "=================================================="
echo "1. Running Tests..."
echo "=================================================="

rm -Rf .latch
mkdir -p .latch
set +e

# Run tests via latch run test; if config.json is not initialized yet, fall back to pest
if [ -f ".latch/config.json" ]; then
    php pncagent run test 2>&1 | tee .latch/build_temp.log
    TEST_EXIT_CODE=${PIPESTATUS[0]}
else
    echo "Notice: .latch/config.json not found. Running ./vendor/bin/pest directly..."
    ./vendor/bin/pest 2>&1 | tee .agent/build_temp.log
    TEST_EXIT_CODE=${PIPESTATUS[0]}
fi

set -e

if [ $TEST_EXIT_CODE -ne 0 ]; then
    echo "=================================================="
    echo "Tests failed! Aborting the build process."
    echo "[$(date)] Build aborted due to test failures:" > .agent/build.log
    cat .agent/build_temp.log >> .agent/build.log
    rm -f .agent/build_temp.log
    echo "Log saved to: .latch/build.log"
    echo "=================================================="
    exit 1
fi

rm -f .latch/build_temp.log
echo "Tests passed!"

# Ensure dev dependencies are restored if the build errors out or is aborted
restore_dev_dependencies() {
    echo "Restoring local development dependencies..."
    composer install --quiet || true
}
trap restore_dev_dependencies EXIT

echo "=================================================="
echo "2. Optimizing Vendor & Pruning Dev Packages..."
echo "=================================================="

# Strip Pest, PHPUnit, and Mockery from the build archive
composer install \
    --no-dev \
    --prefer-dist \
    --optimize-autoloader \
    --classmap-authoritative \
    --no-progress \
    --no-interaction \
    --quiet


# Ensure box.json has Gzip compression and blacklists enabled
if [ ! -f "box.json" ]; then
    cat << 'BOXEOF' > box.json
{
    "chmod": "0755",
    "compression": "GZ",
    "blacklist": [
        "vendor/**/tests",
        "vendor/**/Tests",
        "vendor/**/test",
        "vendor/**/Test",
        "vendor/**/phpunit.xml*",
        "vendor/**/*.md",
        "vendor/**/*.rst",
        "vendor/**/.github",
        "vendor/**/docs",
        "vendor/**/doc"
    ]
}
BOXEOF
fi

echo "=================================================="
echo "3. Compiling PncLatch..."
echo "=================================================="

# Clean prior build artifacts
rm -rf builds/pnclatch

# Compile binary as 'pnclatch' with automated build-version to avoid interactive prompts
BUILD_VER="$(date +%Y.%m.%d-%H%M)"
php pnclatch app:build pnclatch --build-version="${BUILD_VER}"

# Safeguard: if Box compiled it as 'builds/php', rename it to 'builds/pnclatch'
if [ ! -f "builds/pnclatch" ] && [ -f "builds/php" ]; then
    mv builds/php builds/pnclatch
fi

if [ ! -f "builds/pnclatch" ]; then
    echo "ERROR: Compilation failed. 'builds/pnclatch' was not created."
    exit 1
fi

echo "Moving compiled binary to ~/.local/bin..."
mkdir -p "${HOME}/.local/bin"
cp -f builds/pnclatch "${HOME}/.local/bin/pnclatch"
chmod +x "${HOME}/.local/bin/pnclatch"

# Also sync to /usr/local/bin if writable
if [ -w "/usr/local/bin" ]; then
    cp -f builds/pnclatch /usr/local/bin/pnclatch
    chmod +x /usr/local/bin/pnclatch
fi

# Refresh shell command cache
hash -r 2>/dev/null || rehash 2>/dev/null || true

echo "=================================================="
echo "Optimized Binary Details:"
echo "=================================================="
ls -ahl "${HOME}/.local/bin/pnclatch" | awk '{print "Path: "$9 "\nSize: "$5}'

echo "=================================================="
echo "4. Initializing Workspace & Restoring Dev..."
echo "=================================================="
"${HOME}/.local/bin/pnclatch" --version
"${HOME}/.local/bin/pnclatch" init pnclatch

# Restore dev dependencies for active development
restore_dev_dependencies
trap - EXIT

echo "Build complete. You can now run 'pnclatch' from any directory."
