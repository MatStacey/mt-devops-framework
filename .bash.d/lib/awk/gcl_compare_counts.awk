# Joins two "count<TAB>key..." files into "countA<TAB>countB<TAB>key..." rows,
# with 0 where a key is in only one of them.
BEGIN { FS = "\t" }
NF {
  key = substr($0, length($1) + 2)
  if (FILENAME == ARGV[1]) a[key] = $1
  else b[key] = $1
  seen[key] = 1
}
END {
  for (key in seen) printf "%d\t%d\t%s\n", a[key], b[key], key
}
