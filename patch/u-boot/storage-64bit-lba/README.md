# U-Boot: disks above 2 TiB

Shared by several boards: add `storage-64bit-lba` to `BOOTPATCHDIR`. The same files apply to v2026.07 and v2026.10.

The number after `storage-lba64-` is the group. Each group goes upstream on its own. Delete its files when the U-Boot of every board that uses this directory contains it.

| Group | Content | Upstream |
|---|---|---|
| 1-cmd-blk | full block numbers in `scsi read`, `mmc read`, ... | Shi Liang, on the list |
| 2-ahci-capacity | AHCI disks are reported one sector too large | Ricardo Pardini, on the list |
| 3-scsi | READ(16), WRITE(16), protective MBR | Igor Velkov, on the list |
| 4-cmd | `read`, `ums`, `gpt`, `blkmap` commands | not sent |
| 5-blk | 64-bit block numbers on 32-bit boards | not sent |

`patch/u-boot/v2026.10/rk35xx-sata-fixes-v2.patch` already contains group 2. A board that uses v2026.10 needs an empty file with the name of the group 2 patch in `board_<board>/`.
