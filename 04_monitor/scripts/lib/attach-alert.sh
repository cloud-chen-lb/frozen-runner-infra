#!/usr/bin/env bash
# 把已存在的通知管道附加到已存在的告警。不建立管道、檢查或告警。
attach_alert_channel() {
  local target="$1" type="$2" display="$3"
  local project="$GOOGLE_PROJECT_ID" policy_display channels count channel policies id payload policy format
  policy_display="${PROJECT_NAME}-${target}-cosigner-health-failure"
  [[ "$target" != main-app ]] || policy_display="$MONITORING_MAIN_APP_POLICY_NAME"

  # 列出指定專案的通知管道，僅讀取名稱、顯示名稱與類型。
  channels="$(gcloud beta monitoring channels list --project="$project" --type="$type" --format='json(name,displayName,type)')" || { printf '管道查詢失敗\n' >&2; exit 1; }
  count="$(jq -er --arg display "$display" '[.[] | select(.displayName == $display)] | length' <<<"$channels")" || { printf '管道查詢失敗\n' >&2; exit 1; }
  [[ "$count" != 0 ]] || { printf '找不到管道\n' >&2; exit 1; }
  channel="$(jq -er --arg display "$display" --arg type "$type" --arg project "$project" '[.[] | select(.displayName == $display)] | if length == 1 and .[0].type == $type and (.[0].name | type == "string" and test("\\Aprojects/(" + $project + "|[0-9]+)/notificationChannels/[0-9]+\\z")) then .[0].name else error("invalid channel") end' <<<"$channels" 2>/dev/null)" || { printf '管道結果不唯一或無效\n' >&2; exit 1; }

  # 列出指定專案的告警政策；主應用另讀提醒策略，商戶僅讀取通知管道。
  format='json(name,displayName,notificationChannels)'
  [[ "$target" != main-app ]] || format='json(name,displayName,notificationChannels,alertStrategy.notificationChannelStrategy)'
  policies="$(gcloud monitoring policies list --project="$project" --format="$format")" || { printf '政策查詢失敗\n' >&2; exit 1; }
  count="$(jq -er --arg display "$policy_display" '[.[] | select(.displayName == $display)] | length' <<<"$policies")" || { printf '政策查詢失敗\n' >&2; exit 1; }
  [[ "$count" != 0 ]] || { printf '找不到政策\n' >&2; exit 1; }
  policy="$(jq -ec --arg display "$policy_display" '[.[] | select(.displayName == $display)] | if length == 1 then .[0] else error("invalid policy") end' <<<"$policies" 2>/dev/null)" || { printf '政策結果不唯一或無效\n' >&2; exit 1; }
  # gcloud 欄位投影會省略空的 notificationChannels，視為尚未接上。
  policy="$(jq -c 'if has("notificationChannels") | not then . + {notificationChannels: []} else . end' <<<"$policy")"
  jq -e '.notificationChannels | type == "array"' >/dev/null <<<"$policy" || { printf '政策通知管道不是陣列\n' >&2; exit 1; }
  if [[ "$target" == main-app ]]; then
    if jq -e --arg c "$channel" '(.notificationChannels | index($c) != null) and ([.alertStrategy.notificationChannelStrategy[]? | select((.notificationChannelNames // []) | index($c) != null)] | length == 1 and .[0].renotifyInterval == "1800s")' >/dev/null <<<"$policy"; then return 0; fi
    id="$(jq -r '.name | split("/") | last' <<<"$policy")"
    payload="$(jq -c --arg c "$channel" '{name, notificationChannels: (if (.notificationChannels | index($c)) == null then .notificationChannels + [$c] else .notificationChannels end), alertStrategy: {notificationChannelStrategy: ([.alertStrategy.notificationChannelStrategy[]? | .notificationChannelNames = ((.notificationChannelNames // []) - [$c]) | select(.notificationChannelNames | length > 0)] + [{notificationChannelNames:[$c],renotifyInterval:"1800s"}])}}' <<<"$policy")"
    # 僅更新通知管道與其提醒策略，保留政策其他欄位。
    _monitoring_api_send PATCH "https://monitoring.googleapis.com/v3/projects/${project}/alertPolicies/${id}?updateMask=notificationChannels,alertStrategy.notificationChannelStrategy" "$payload" '' private
    return
  fi
  if jq -e --arg channel "$channel" '.notificationChannels | index($channel) != null' >/dev/null <<<"$policy"; then exit 0; fi
  id="$(jq -r '.name | split("/") | last' <<<"$policy")"
  payload="$(jq -c --arg channel "$channel" '{name, notificationChannels: (.notificationChannels + [$channel])}' <<<"$policy")"
  _monitoring_api_send PATCH \
    "https://monitoring.googleapis.com/v3/projects/${project}/alertPolicies/${id}?updateMask=notificationChannels" \
    "$payload" '' private
}
