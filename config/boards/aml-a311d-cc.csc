# Amlogic A311D 2/4GB RAM eMMC GBE USB3
BOARD_NAME="Alta"
BOARD_VENDOR="libre-computer"
BOARDFAMILY="meson-g12b"
BOARD_MAINTAINER="Tonymac32"
INTRODUCED="2022"
KERNEL_TARGET="current,edge"
KERNEL_TEST_TARGET="current"
MODULES_BLACKLIST="simpledrm" # SimpleDRM conflicts with Panfrost
FULL_DESKTOP="yes"
SERIALCON="ttyAML0"
BOOT_LOGO="desktop"
BOOT_FDT_FILE="amlogic/meson-g12b-a311d-libretech-cc.dtb"

enable_extension "grub-with-dtb"
