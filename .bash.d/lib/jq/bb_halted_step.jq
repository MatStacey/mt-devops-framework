# Finds the step a run is halted on because another run holds its deployment environment.
#   stdin:  pipeline step array
#   --arg stage        stage name of a halted step
#   --arg reason_type  halt reason type
#   output: "step uuid<TAB>step name<TAB>environment<TAB>holder build number<TAB>holder state", "-" for whatever is missing;
#           nothing when no step is halted that way
[.[]
 | select(.state.name == "PENDING" and .state.stage.name == $ARGS.named.stage and .state.stage.reason.type == $ARGS.named.reason_type)][0]
| select(. != null)
| .state.stage.reason as $reason
| [(.uuid // "-"), (.name // "-"), ($reason.environment.name // "-"),
   (($reason.pipeline_.build_number // "-") | tostring), ($reason.pipeline_.state.name // "-")]
| @tsv
