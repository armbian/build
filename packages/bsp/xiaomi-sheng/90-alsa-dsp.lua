-- WirePlumber 0.4 (Ubuntu noble) counterpart of 90-alsa-dsp.conf.
-- The sheng DSP card has no usable ACP profiles; use the raw ALSA card so a
-- Dummy Output is not created instead of the speakers.
alsa_monitor.rules = alsa_monitor.rules or {}
table.insert(alsa_monitor.rules, {
  -- Only the sheng DSP card: other ALSA cards must keep ACP handling.
  -- WirePlumber 0.4 "matches" uses shell-style wildcards, not Lua patterns.
  matches = {
    { { "device.name", "matches", "alsa_card.sm8550*" } },
    { { "device.name", "matches", "alsa_card.Xiaomi*" } },
    { { "device.name", "matches", "alsa_card.platform-sound*" } },
  },
  apply_properties = { ["api.alsa.use-acp"] = false }
})
