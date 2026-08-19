#!/bin/bash
set -e

# Make sure cargo is in PATH even if run with sudo
export PATH=$PATH:/home/tom/.cargo/bin
export PATH=$PATH:/root/.cargo/bin
export CARGO_HOME=/home/tom/.cargo
export RUSTUP_HOME=/home/tom/.rustup

# Force musl-gcc for C dependencies when targeting musl
export CC_x86_64_unknown_linux_musl="musl-gcc"
export CXX_x86_64_unknown_linux_musl="musl-gcc"
export CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER="musl-gcc"

echo "=== M21.9: NATIVE RUST INITRAMFS BUILD ==="
WORK_DIR="/tmp/lexicon_rust_initramfs"
TARGET_BIN="/home/tom/orq_GPU/orq_system/core/m21/qemu_disk/lexicon_initramfs_rust.cpio.gz"
RUST_BIN="/home/tom/orq_GPU/lexicon_core/rust/lex_os_pid1/target/x86_64-unknown-linux-musl/release/lex_os_pid1"
Z1_BIN="/home/tom/orq_GPU/lexicon_core/rust/lex_z1_server/target/x86_64-unknown-linux-musl/release/lex_z1_server"
Z2_BIN="/home/tom/orq_GPU/lexicon_core/rust/lex_z2_server/target/x86_64-unknown-linux-musl/release/lex_z2_server"
SLM_BIN="/home/tom/orq_GPU/lexicon_core/rust/lex_slm_server/target/x86_64-unknown-linux-musl/release/lex_slm_server"
VMLINUZ="/home/tom/orq_GPU/orq_system/core/m21/qemu_disk/vmlinuz"
echo "Compiling lex_os_pid1..."
cd /home/tom/orq_GPU/lexicon_core/rust/lex_os_pid1
cargo build --release --target x86_64-unknown-linux-musl
cd - > /dev/null

echo "Compiling lex_z1_server..."
cd /home/tom/orq_GPU/lexicon_core/rust/lex_z1_server
cargo build --release --target x86_64-unknown-linux-musl
cd - > /dev/null

echo "Compiling lex_z2_server..."
cd /home/tom/orq_GPU/lexicon_core/rust/lex_z2_server
cargo build --release --target x86_64-unknown-linux-musl
cd - > /dev/null



if [ ! -f "$RUST_BIN" ]; then
    echo "ERROR: Rust PID 1 binary not found at $RUST_BIN!"
    exit 1
fi

if [ ! -f "$Z1_BIN" ]; then
    echo "ERROR: Z1 Server binary not found at $Z1_BIN!"
    exit 1
fi

if [ ! -f "$Z2_BIN" ]; then
    echo "ERROR: Z2 Server binary not found at $Z2_BIN!"
    exit 1
fi



echo "STEP 1: Cleaning working directory..."
rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"

echo "STEP 2: Creating bare directory structure..."
mkdir -p "$WORK_DIR/proc"
mkdir -p "$WORK_DIR/sys"
mkdir -p "$WORK_DIR/dev"
mkdir -p "$WORK_DIR/run"
mkdir -p "$WORK_DIR/mnt"
mkdir -p "$WORK_DIR/usr/bin"
mkdir -p "$WORK_DIR/lib/modules"
mkdir -p "$WORK_DIR/etc"

# Create mdev.conf to auto-load modules for hotplugged devices (like USB keyboards)
cat << 'EOF' > "$WORK_DIR/etc/mdev.conf"
$MODALIAS=.* 0:0 660 @/sbin/modprobe "$MODALIAS"
EOF

echo "STEP 2.5: Injecting Kernel Modules using Proven Methodology..."
KERNEL_VER=$(uname -r)
mkdir -p "$WORK_DIR/lib/modules/$KERNEL_VER/kernel/drivers"
for drv in nvme input hid usb video virtio block net gpu/drm i2c pinctrl mfd sound; do
    if [ -d "/lib/modules/$KERNEL_VER/kernel/drivers/$drv" ]; then
        cp -r "/lib/modules/$KERNEL_VER/kernel/drivers/$drv" "$WORK_DIR/lib/modules/$KERNEL_VER/kernel/drivers/"
    fi
done

# NVIDIA Proprietary Drivers (DKMS)
if [ -d "/lib/modules/$KERNEL_VER/updates/dkms" ]; then
    mkdir -p "$WORK_DIR/lib/modules/$KERNEL_VER/updates"
    cp -r "/lib/modules/$KERNEL_VER/updates/dkms" "$WORK_DIR/lib/modules/$KERNEL_VER/updates/"
fi

echo "STEP 2.6: Injecting Critical Firmware (Network & GPU)..."
mkdir -p "$WORK_DIR/lib/firmware"
# Realtek Network Firmware
if [ -d "/lib/firmware/rtl_nic" ]; then
    cp -r "/lib/firmware/rtl_nic" "$WORK_DIR/lib/firmware/"
fi
# Intel Network Firmware
if [ -d "/lib/firmware/intel" ]; then
    cp -r "/lib/firmware/intel" "$WORK_DIR/lib/firmware/"
fi
# AMD/Intel/NVIDIA GPU Firmware
if [ -d "/lib/firmware/amdgpu" ]; then
    cp -r "/lib/firmware/amdgpu" "$WORK_DIR/lib/firmware/"
fi
if [ -d "/lib/firmware/i915" ]; then
    cp -r "/lib/firmware/i915" "$WORK_DIR/lib/firmware/"
fi
if [ -d "/lib/firmware/nvidia" ]; then
    cp -r "/lib/firmware/nvidia" "$WORK_DIR/lib/firmware/"
fi
if [ -d "/lib/firmware/nouveau" ]; then
    cp -r "/lib/firmware/nouveau" "$WORK_DIR/lib/firmware/"
fi

# Remove legacy usbkbd and usbmouse to prevent hijacking from usbhid
find "$WORK_DIR/lib/modules/$KERNEL_VER/kernel/drivers/hid/usbhid" -name "usbkbd.ko*" -delete 2>/dev/null || true
find "$WORK_DIR/lib/modules/$KERNEL_VER/kernel/drivers/hid/usbhid" -name "usbmouse.ko*" -delete 2>/dev/null || true

# Decompress ZSTD for Busybox compatibility
find "$WORK_DIR/lib/modules/$KERNEL_VER" -name "*.ko.zst" -exec zstd -d --rm {} \; 2>/dev/null || true

# Generate modules.dep so modprobe can resolve dependencies (like crypto for nvme-auth)
depmod -a -b "$WORK_DIR" "$KERNEL_VER" || true


echo "STEP 3: Copying binaries..."
cp "$RUST_BIN" "$WORK_DIR/init"
chmod +x "$WORK_DIR/init"

# Inject Dummy Z4 Python Script
mkdir -p "$WORK_DIR/bin"
cp "/home/tom/orq_GPU/scripts/m21/test_fb_injector.py" "$WORK_DIR/bin/test_fb_injector.py"
chmod +x "$WORK_DIR/bin/test_fb_injector.py"

# Inject Busybox and create symlinks for ALL applets (sh, modprobe, mdev, cat, etc.)
if [ -f "/bin/busybox" ]; then
    cp "/bin/busybox" "$WORK_DIR/bin/busybox"
    chmod +x "$WORK_DIR/bin/busybox"
    
    # We MUST install the symlinks so that /sbin/modprobe, /sbin/mdev, etc. exist!
    # Without these, mdev's rules and script executions will fail with "not found"
    # chroot into WORK_DIR temporarily to install symlinks relative to it
    # Actually, busybox --install can take a destination dir if we just do it manually, 
    # but the safest way is to use chroot or loop through --list.
    for i in $(/bin/busybox --list); do
        ln -s /bin/busybox "$WORK_DIR/bin/$i" 2>/dev/null || true
        ln -s /bin/busybox "$WORK_DIR/sbin/$i" 2>/dev/null || true
        ln -s /bin/busybox "$WORK_DIR/usr/bin/$i" 2>/dev/null || true
        ln -s /bin/busybox "$WORK_DIR/usr/sbin/$i" 2>/dev/null || true
    done
fi

# Z2 is now executed from the sovereign persistent disk.
# We no longer inject it into the initramfs.

echo "STEP 4: Packaging CPIO..."
cd "$WORK_DIR"
find . -print0 | cpio --null -ov --format=newc | gzip -9 > "$TARGET_BIN"
cd - > /dev/null

echo "=== BUILD COMPLETE ==="
echo "Output: orq_system/core/m21/qemu_disk/lexicon_initramfs_rust.cpio.gz"

HOST_KERNEL="/boot/vmlinuz-$(uname -r)"
if [ -f "$HOST_KERNEL" ]; then
    cp "$HOST_KERNEL" "/home/tom/orq_GPU/orq_system/core/m21/qemu_disk/vmlinuz"
    echo "Copied exact host kernel to qemu_disk/vmlinuz to prevent vermagic mismatches"
fi

SOVEREIGN_DISK_DIR="orq_system/core/m21/qemu_disk/sovereign_drive"
SOVEREIGN_IMG="orq_system/core/m21/qemu_disk/sovereign.img"
echo "Populating Sovereign Drive (ext2 rootless)..."
mkdir -p "$SOVEREIGN_DISK_DIR/bin"
cp "$Z1_BIN" "$SOVEREIGN_DISK_DIR/bin/z1_server.elf"
cp "$Z2_BIN" "$SOVEREIGN_DISK_DIR/bin/z2_server.elf"


mke2fs -F -t ext2 -d "$SOVEREIGN_DISK_DIR" "$SOVEREIGN_IMG" 300M

echo "=== BUILD COMPLETE ==="
