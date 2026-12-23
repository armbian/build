/*
 * testFan - thermal fan control from the A733 XuanTie E902.
 *
 * The Cubie A7A fan is a 5 V two-wire fan switched on its low side by an
 * AO3416A MOSFET. The gate is driven by PL9. This firmware configures PL9
 * as a GPIO output and generates the PWM in software, so no Linux PWM
 * driver is needed.
 *
 * It reads THS sensor 0 (CPU) at 0x02522000 and maps temperature to duty:
 *   <= 40 C -> 50 %, 40..70 C -> linear, >= 70 C -> 100 %.
 *
 * Linux can override the duty on mailbox channel 1 with a value 0..255.
 * Sending 256 returns control to the thermal curve.
 */

#include <stdint.h>
#include "hal/trace.hpp"
#include "hal/timer.hpp"
#include "hal/msgbox.hpp"

/* R_PIO on the A733 (pinctrl@7025000) */
#define R_PIO_BASE      0x07025000u
#define PL_CFG1         (*(volatile uint32_t *)(R_PIO_BASE + 0x04u))
#define PL_DATA         (*(volatile uint32_t *)(R_PIO_BASE + 0x10u))
#define PL9_PIN         9u

/* A733 THS, H6 register layout, sensor 0 = CPU */
#define THS_BASE        0x02522000u
#define THS_CTRL0       (*(volatile uint32_t *)(THS_BASE + 0x00u))
#define THS_ENABLE      (*(volatile uint32_t *)(THS_BASE + 0x04u))
#define THS_PC          (*(volatile uint32_t *)(THS_BASE + 0x08u))
#define THS_DIC         (*(volatile uint32_t *)(THS_BASE + 0x10u))
#define THS_MFC         (*(volatile uint32_t *)(THS_BASE + 0x30u))
#define THS_DATA0       (*(volatile uint32_t *)(THS_BASE + 0xc0u))

#ifndef FAN_DUTY
#define FAN_DUTY        128u
#endif

#define PERIOD_US       25u     /* 40 kHz, same as the vendor DT */

static void ths_init(void)
{
    if (THS_ENABLE != 0) {
        hal::Trace::puts("[fan] THS already enabled by Linux\n");
        return;
    }

    THS_CTRL0 = 48u | (480u << 16);     /* 2 us acquire, 20 us period */
    THS_MFC = 0x5u;                      /* 4-sample average */
    THS_PC = 365u << 12;                 /* 0.25 s conversion period */
    THS_ENABLE = 0x1fu;                  /* five sensors */
    THS_DIC = 0x1fu;
    hal::Trace::puts("[fan] THS initialized\n");
}

/* Raw THS reading to millidegrees Celsius, from the Linux A733 driver. */
static int ths_temp_mc(uint32_t reg)
{
    if (reg > 1769u)
        return (int)(reg - 2822u) * -62;
    return (int)(reg - 2835u) * -59;
}

static uint32_t duty_for_temp(int mc)
{
    if (mc <= 40000)
        return 127u;                     /* 50 %, lowest duty that spins the fan */
    if (mc >= 70000)
        return 255u;                     /* 100 % */
    return 127u + (uint32_t)(mc - 40000) * (255u - 127u) / 30000u;
}

int main(void)
{
    hal::Trace::init();
    hal::Timer::init();
    hal::MsgBox::init();
    ths_init();

    /* PL9: function 01 = GPIO output (CFG1 bits 4..7). */
    uint32_t cfg = PL_CFG1;
    cfg &= ~(0xFu << 4);
    cfg |=  (0x1u << 4);
    PL_CFG1 = cfg;
    PL_DATA &= ~(1u << PL9_PIN);

    volatile uint32_t duty = FAN_DUTY;
    bool manual = false;

    hal::Trace::printf("[fan] PL9 PWM, 25 us period, duty %u/255\n", (unsigned)duty);

    uint32_t cycles = 0;
    uint64_t next_sample = hal::Timer::get_ticks() +
                           1000000ULL * hal::Timer::TICKS_PER_US;

    for (;;) {
        if (hal::MsgBox::is_rx_pending(hal::MsgBox::Channel::Channel1)) {
            auto msg = hal::MsgBox::receive(hal::MsgBox::Channel::Channel1);
            if (msg.has_value()) {
                if (*msg <= 255u) {
                    duty = *msg;
                    manual = true;
                    hal::Trace::printf("[fan] duty set to %u (manual)\n", (unsigned)duty);
                } else if (*msg == 256u) {
                    manual = false;
                    hal::Trace::puts("[fan] thermal control restored\n");
                }
                hal::MsgBox::send(hal::MsgBox::Channel::Channel1, duty);
            }
        }

        if (!manual && hal::Timer::get_ticks() >= next_sample) {
            next_sample = hal::Timer::get_ticks() +
                          1000000ULL * hal::Timer::TICKS_PER_US;
            uint32_t raw = THS_DATA0 & 0xfffu;
            int mc = ths_temp_mc(raw);
            duty = duty_for_temp(mc);
            hal::Trace::printf("[fan] THS raw=%u temp=%d.%03d C duty=%u\n",
                               (unsigned)raw, mc / 1000,
                               (mc < 0 ? -(-mc % 1000) : mc % 1000),
                               (unsigned)duty);
        }

        uint32_t on_us = (PERIOD_US * duty) / 255u;

        if (on_us) {
            PL_DATA |=  (1u << PL9_PIN);
            hal::Timer::delay_us(on_us);
        }

        PL_DATA &= ~(1u << PL9_PIN);
        hal::Timer::delay_us(PERIOD_US - on_us);

        if (++cycles >= 40000u) {
            cycles = 0;
            hal::Trace::printf("[fan] heartbeat duty=%u\n", (unsigned)duty);
        }
    }

    return 0;
}
