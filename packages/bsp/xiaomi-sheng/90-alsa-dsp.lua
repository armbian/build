-- WirePlumber 0.4 (Ubuntu noble) counterpart of 90-alsa-dsp.conf.
-- The sheng DSP card has no usable ACP profiles; use the raw ALSA card so a
-- Dummy Output is not created instead of the speakers.
alsa_monitor.rules = alsa_monitor.rules or {}
table.insert(alsa_monitor.rules, {
  matches = { { { "device.name", "matches", "alsa_card.*" } } },
  apply_properties = { ["api.alsa.use-acp"] = false }
})
