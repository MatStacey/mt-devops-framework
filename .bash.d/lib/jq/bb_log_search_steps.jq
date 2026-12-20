# Lists the steps of a pipeline run that have started, for bb-log-search:
# "uuid<TAB>started_on<TAB>name" rows. Control characters in the name become spaces.
def plain: tostring | gsub("[\u0000-\u001f\u007f-\u009f]"; " ");
.[]
| select(.started_on != null)
| [(.uuid | plain), (.started_on | plain), ((.name // "-") | plain)]
| join("\t")
