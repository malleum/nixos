# weather: current temperature (Celsius) and conditions where this machine is.
#
# Location comes from the public IP (ipinfo.io), so it is city-level and
# follows a VPN's exit. Conditions come from open-meteo; neither needs a key.
#
#   weather         print "<temp> <WMO weather code> <is_day>"
#   weather --bar   also write that to $XDG_RUNTIME_DIR/weather for the
#                   jay-status pill. A failed lookup leaves the file alone;
#                   the pill hides itself once it is stale.
{pkgs}:
pkgs.writeShellApplication {
  name = "weather";
  runtimeInputs = with pkgs; [coreutils curl jq];
  text = ''
    cache="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/weather"

    loc=$(curl -fsS --max-time 20 https://ipinfo.io/loc)
    if [[ ! $loc =~ ^(-?[0-9.]+),(-?[0-9.]+)$ ]]; then
      echo "weather: no location from ipinfo.io" >&2
      exit 1
    fi

    # `+ 0` turns a rounded -0 into 0.
    now=$(curl -fsS --max-time 20 "https://api.open-meteo.com/v1/forecast?latitude=''${BASH_REMATCH[1]}&longitude=''${BASH_REMATCH[2]}&current=temperature_2m,weather_code,is_day" \
      | jq -er '.current | "\((.temperature_2m | round) + 0) \(.weather_code) \(.is_day)"')

    echo "$now"
    if [[ ''${1-} == --bar ]]; then
      echo "$now" > "$cache.tmp"
      mv "$cache.tmp" "$cache"
    fi
  '';
}
