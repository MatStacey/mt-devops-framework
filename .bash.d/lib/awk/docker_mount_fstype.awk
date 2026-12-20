# Prints the filesystem type of each mount point listed in $MOUNT_DESTS (one
# per line), in the same order, reading /proc/self/mounts on stdin. "-" when
# there is no entry for it. Octal escapes such as \040 in the mounts are
# decoded; when a mount point is mounted over more than once, the last wins.
function decode(text,    out, code) {
  out = ""
  while (match(text, /\\[0-7][0-7][0-7]/)) {
    code = substr(text, RSTART + 1, 3)
    out = out substr(text, 1, RSTART - 1) sprintf("%c", (substr(code, 1, 1) * 64) + (substr(code, 2, 1) * 8) + substr(code, 3, 1))
    text = substr(text, RSTART + RLENGTH)
  }
  return out text
}
BEGIN {
  wanted_count = split(ENVIRON["MOUNT_DESTS"], wanted, "\n")
  for (i = 1; i <= wanted_count; i++) is_wanted[wanted[i]] = 1
}
{
  point = decode($2)
  if (point in is_wanted) fstype[point] = $3
}
END {
  for (i = 1; i <= wanted_count; i++) print ((wanted[i] in fstype) ? fstype[wanted[i]] : "-")
}
