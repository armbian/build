# A733 overlays

## sun60i-a733-cubie-a7a-pwm-fan.dtbo

Prepares the Cubie A7A fan for Linux thermal control. The board uses a
5 V two-wire fan with a low-side AO3416A MOSFET driven by PL9, function
s_pwm0 channel 7.

The mainline 7.3 kernel has no driver for the A733 `sunxi-pwm-v204`
controller. The overlay adds the controller and the `pwm-fan` device so
they bind once a driver exists. Until then, the E902 firmware
`testFan.elf` drives PL9 directly with software PWM.
