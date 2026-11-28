#!/bin/bash
# skyrim_weather.sh - Enhanced for your Conky
#
# Output format: "<flavor text>|<category>"
#   flavor text -- the themed string shown on the HUD (unchanged behavior)
#   category    -- one of clear/cloud/overcast/fog/wind/rain/storm/snow/
#                  cold/hot/dust/unknown, consumed by skyrim_anim.lua to
#                  pick which hand-drawn weather icon to draw. Never shown
#                  as text itself.
#
# ================== LOCATION ====================================
# Location now lives in ~/.conky/location.conf instead of being hardcoded
# here, so upgrading this script doesn't clobber your setting. That file
# is a single line:
#     LOCATION="Henderson+KY"
# For U.S. cities:      City+State     (example: Cincinnati+OH)
# For other countries:  City           (example: London, Paris, Tokyo)
# Use + instead of spaces (e.g., New+York+NY)
#
# If ~/.conky/location.conf doesn't exist, or exists but LOCATION is left
# blank, this script falls back to wttr.in's own IP-based auto-location
# (asking it for weather with no location segment at all lets it geolocate
# from the requesting connection, i.e. your own IP -- no manual setup
# required).
# ================================================================

LOCATION_CONF="$HOME/.conky/location.conf"
LOCATION=""

if [[ -f "$LOCATION_CONF" ]]; then
    # shellcheck disable=SC1090
    source "$LOCATION_CONF"
fi

if [[ -n "$LOCATION" ]]; then
    weather_url="wttr.in/${LOCATION}?format=%C"
else
    # No location configured -- omit the location segment entirely so
    # wttr.in auto-detects from the requesting IP.
    weather_url="wttr.in/?format=%C"
fi

raw_weather=$(curl -fsS --max-time 3 "$weather_url" \
    | tr '[:upper:]' '[:lower:]' \
    | xargs)

if [[ -z "$raw_weather" ]]; then
    echo "Alduin's Mist|fog"
    exit 0
fi

case "$raw_weather" in
    *clear*|*sunny*)
        echo "Clear Skies|clear"
        ;;
    *partly*cloudy*|*mostly*cloudy*|*mostly*sunny*)
        echo "Whiterun Skies|cloud"
        ;;
    *overcast*)
        echo "Overcast Plains|overcast"
        ;;
    *cloud*)
        echo "Cloud District|cloud"
        ;;
    *mist*|*haze*)
        echo "Alduin's Mist|fog"
        ;;
    *freezing*fog*)
        echo "Frozen Veil|fog"
        ;;
    *fog*)
        echo "Alduin's Mist|fog"
        ;;
    *wind*|*breez*|*gale*)
        echo "Kyne's Breath|wind"
        ;;
    *light*rain*|*drizzle*)
        echo "Light Tears of Mara|rain"
        ;;
    *patchy*rain*|*shower*)
        echo "Passing Showers|rain"
        ;;
    *heavy*rain*)
        echo "Mara's Sorrow|storm"
        ;;
    *rain*)
        echo "Tears of Mara|rain"
        ;;
    *thunder*|*storm*)
        echo "Thundering Thuum|storm"
        ;;
    *blizzard*|*heavy*snow*)
        echo "Breath of the World-Eater|snow"
        ;;
    *snow*|*sleet*|*ice*)
        echo "Winterhold Snow|snow"
        ;;
    *frost*)
        echo "Frostfall|cold"
        ;;
    *smoke*|*ash*)
        echo "Solstheim Ashfall|dust"
        ;;
    *dust*|*sand*)
        echo "Red Mountain Winds|dust"
        ;;
    *hot*)
        echo "Redguard Sun|hot"
        ;;
    *cold*)
        echo "The Pale|cold"
        ;;
    *)
        echo "Skyrim Mists|unknown"
        ;;
esac
