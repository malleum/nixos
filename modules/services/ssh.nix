{
  flake.modules.nixos.base = {
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        # Keys only. Without this, PAM's keyboard-interactive prompt still
        # accepted the login password (bots on minimus were trying it).
        KbdInteractiveAuthentication = false;
        # Nothing needs an interactive root session: joshammer is in wheel and
        # wheelNeedsPassword is off, so `ssh <host>` + sudo covers admin work.
        PermitRootLogin = "no";
      };
    };
  };
}
