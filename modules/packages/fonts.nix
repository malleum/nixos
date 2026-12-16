{
  flake.modules.nixos.base = {pkgs, ...}: {
    fonts.packages = with pkgs; [
      nerd-fonts.jetbrains-mono
      noto-fonts
      noto-fonts-color-emoji
    ];

    # Terminals ask for JetBrainsMono by name, and fontconfig's fallback for a
    # glyph it lacks ranks Unifont (monochrome) and Noto Sans Symbols above Noto
    # Color Emoji, so newer emoji like 🫪 (and even 👍) came out black and white.
    # Put the colour emoji font right behind it instead.
    fonts.fontconfig.localConf = ''
      <alias binding="same">
        <family>JetBrainsMono Nerd Font Mono</family>
        <prefer>
          <family>JetBrainsMono Nerd Font Mono</family>
          <family>Noto Color Emoji</family>
        </prefer>
      </alias>
    '';
  };
}
