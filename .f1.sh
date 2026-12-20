set -u
export PATH=/home/competition/.cargo/bin:$PATH
cd /home/competition/vpp-serve
export PHP_SDK_PATH=/home/competition/phpbuild/sdk-8.5.13-nts
export LD_LIBRARY_PATH=/home/competition/phpbuild/sdk-8.5.13-nts/lib
cargo test --release -p volucer-php-ffi --features host,serve 2>&1 | grep -E "^(test result|running|error|warning: unused)" | head -30