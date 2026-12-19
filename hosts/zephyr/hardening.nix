# Host hardening that isn't tied to one service. Kept small on purpose:
# each line closes a concrete gap on a laptop that has guest shell users.
# Not here on purpose: tailnet scoping (glitch: leave the tailnet as is).
{ ... }:
{
  # The boot menu editor lets anyone at the keyboard append `init=/bin/sh`
  # and get a root shell. The disk isn't encrypted, so this is the cheap half.
  boot.loader.systemd-boot.editor = false;
  # Keep /boot (487M) from filling up with old generations.
  boot.loader.systemd-boot.configurationLimit = 20;

  # Only wheel can even execute sudo, so a sudo bug isn't exposed to guests.
  security.sudo.execWheelOnly = true;

  # Guest accounts have shells: do not hand them kernel addresses or the kernel log.
  boot.kernel.sysctl = {
    "kernel.dmesg_restrict" = 1;
    "kernel.kptr_restrict" = 2;
  };
}
