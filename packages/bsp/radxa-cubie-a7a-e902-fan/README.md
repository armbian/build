# A733 E902 fan firmware

`main.cpp` is the bare-metal firmware that drives the Cubie A7A fan from
the XuanTie E902. It configures PL9 as a GPIO output, generates the PWM
in software, reads THS sensor 0 and maps temperature to duty.

The Armbian build compiles it with the xPack RISC-V toolchain and installs
the ELF plus the start service into the image. See
`config/boards/radxa-cubie-a7a.csc` for the build hooks.
