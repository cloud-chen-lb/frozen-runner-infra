# 僅以合成資料測試實際輸出的政策，不代表 Monitoring 的實際行為。
def condition: .conditions[0].conditionThreshold;
def selectors:
  condition.filter | split(" AND ") |
  map(capture("^(?<key>[a-z_.]+)=\"(?<value>[a-zA-Z0-9_./-]+)\"$")) as $pairs |
  if ($pairs | length) != ($pairs | map(.key) | unique | length) then error("duplicate filter")
  else reduce $pairs[] as $pair ({}; .[$pair.key] = $pair.value) end;
def samples($values): [range(0; 3) as $i | [(($i + 1) * 300), $values[$i]]];
def stream($labels; $source; $values): {labels: ($labels + {"metric.label.synthetic_source": $source}), values: samples($values)};
def evaluate($policy; $streams):
  ($policy | condition) as $c |
  $c.aggregations[0] as $a |
  if ($a.alignmentPeriod != "300s" or $a.perSeriesAligner != "ALIGN_NEXT_OLDER" or
      $a.crossSeriesReducer != "REDUCE_COUNT_FALSE" or
      (($a.groupByFields // []) | index("metric.label.checker_location") != null) or
      $c.comparison != "COMPARISON_GT" or $c.duration != "300s" or
      (if ($c | has("trigger")) then $c.trigger else {count:1} end) != {count:1}) then error("unexpected aggregation") else . end |
  ($policy | selectors) as $wanted |
  [$streams[] | select(.labels as $labels | all($wanted | keys[]; . as $key | $labels[$key] == $wanted[$key]))] as $selected |
  if ($selected | length) == 0 then error("no selected series") else . end |
  [$selected | group_by([.labels[($a.groupByFields // [])[]]])[] |
  unique_by(.labels) as $group |
  reduce [300,600,900][] as $boundary
    ({since:null, result:[]};
      [$group[] | [.values[] | select(.[0] <= $boundary)] | if length == 0 then empty else max_by(.[0])[1] end] as $values |
      if ($values | length) == 0 or ([$values[] | select(. == false)] | length) <= $c.thresholdValue
      then .since = null | .result += [false]
      else .since = (.since // $boundary) | .result += [($boundary - .since) >= 300] end
    ) | .result] | [range(0;3) as $i | any(.[]; .[$i])];

if length != 2 then error("expected two captured policies") else . end |
.[0] as $policy | .[1] as $other_policy |
($policy | selectors) as $first | ($other_policy | selectors) as $second |
if $first["metric.label.check_id"] == $second["metric.label.check_id"] or
   $first["resource.label.service_name"] == $second["resource.label.service_name"]
then error("merchant filters overlap") else . end |
stream($first; "synthetic-a"; [false,false,false]) as $one |
stream($first; "synthetic-b"; [true,false,false]) as $two |
stream($second; "synthetic-c"; [false,false,false]) as $other |
(evaluate($policy; [$one,$two,$other]) == [false,false,true]) and
(evaluate($policy; [$one,$one,$other]) == [false,false,false]) and
(evaluate($policy; [$one,$other]) == [false,false,false]) and
all(["resource.label.project_id", "resource.label.location", "resource.label.namespace_name", "resource.label.service_name", "metric.label.check_id"][];
  . as $key | ($first | .[$key] += "-wrong") as $wrong |
  evaluate($policy; [$one,stream($wrong; "synthetic-d"; [false,false,false])]) == [false,false,false])
