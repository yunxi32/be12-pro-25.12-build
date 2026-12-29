# BE12 Pro 25.12 security build

The source is chasey-dev/immortalwrt-mt798x-rebase at c98177b34b330217b1a32b2cb693e44e93dd0a35 (25.12-dev-wifi7).
Selected Linux patch sets and core packages come from the same maintainer at 907179cbd514dc1eb4e23b9f31908fe651c57e62 (25.12).
The build tests Linux 6.12.123 and uses the 6.12.122 baseline if newer kernel patches conflict.
The actual kernel is recorded in profiles.json and validation.json.
The device tree, vendor Wi-Fi 7 driver and low-memory preset are retained.
Feeds are pinned in the workflow. No device configuration is needed.

Verify checksums, firmware compatibility, recovery access and configuration backups before any installation.
This workflow only builds and validates images.
