#!/bin/bash
# skyrim_date.sh - Skyrim/Tamriel full date with birthsign

months=(
  "Morning Star"     # January   The Ritual
  "Sun's Dawn"       # February  The Lover
  "First Seed"       # March     The Lord
  "Rain's Hand"      # April     The Mage
  "Second Seed"      # May       The Shadow
  "Mid Year"         # June      The Steed
  "Sun's Height"     # July      The Apprentice
  "Last Seed"        # August    The Warrior
  "Hearthfire"       # September The Lady
  "Frostfall"        # October   The Tower
  "Sun's Dusk"       # November  The Atronach
  "Evening Star"     # December  The Thief
)

birthsigns=(
  "The Ritual"
  "The Lover"
  "The Lord"
  "The Mage"
  "The Shadow"
  "The Steed"
  "The Apprentice"
  "The Warrior"
  "The Lady"
  "The Tower"
  "The Atronach"
  "The Thief"
)

weekdays=(
  "Sundas"    # 0 Sunday
  "Morndas"   # 1 Monday
  "Tirdas"    # 2 Tuesday
  "Middas"    # 3 Wednesday
  "Turdas"    # 4 Thursday
  "Fredas"    # 5 Friday
  "Loredas"   # 6 Saturday
)

day=$(date +%-d)
month_index=$(($(date +%-m) - 1))
weekday_index=$(date +%w)

echo "${weekdays[$weekday_index]}, ${months[$month_index]} $day (${birthsigns[$month_index]})"
