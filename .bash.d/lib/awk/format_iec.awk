# Prints -v bytes=<n> with an IEC suffix, as `numfmt --to=iec` does: rounded
# up, with one decimal below 10 of a unit.
function round_up(value,    whole) {
  whole = int(value)
  return whole < value ? whole + 1 : whole
}

BEGIN {
  value = bytes + 0
  if (value < 1024) {
    printf "%.0f\n", value
    exit
  }
  split("K M G T P E", units, " ")
  for (i = 0; value >= 1024; i++) value /= 1024
  tenths = round_up(value * 10) / 10
  if (tenths < 10) printf "%.1f%s\n", tenths, units[i]
  else if (round_up(value) < 1024) printf "%.0f%s\n", round_up(value), units[i]
  else printf "1.0%s\n", units[i + 1]
}
