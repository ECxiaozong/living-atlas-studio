#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=plan
cases=all
limit=1
destination="$PWD/验证/R10整理与用户研究/模型运行"
model=deepseek-flash
endpoint=https://api.deepseek.com
while [[ $# -gt 0 ]]; do
  case "$1" in
    --plan) mode=plan; shift ;;
    --live) mode=live; shift ;;
    --cases) cases="${2:?缺少案例范围}"; shift 2 ;;
    --max-requests) limit="${2:?缺少调用预算}"; shift 2 ;;
    --output) destination="${2:?缺少输出目录}"; shift 2 ;;
    --endpoint) endpoint="${2:?缺少模型服务地址}"; shift 2 ;;
    --model) model="${2:?缺少模型名}"; shift 2 ;;
    --help) echo "整理评价.sh [--plan|--live] [--cases all|E01,E02] [--max-requests 1..36] [--output 目录] [--model 名称] [--endpoint URL]"; exit 0 ;;
    *) echo "未知参数 $1" >&2; exit 2 ;;
  esac
done
export ATLAS_R10_MODE="$mode" ATLAS_R10_CASES="$cases" ATLAS_R10_LIMIT="$limit" ATLAS_R10_OUT="$destination"
export ATLAS_R10_ENDPOINT="$endpoint" ATLAS_R10_MODEL="$model"
exec bash Tools/运行测试.sh --filter OrganizationEvaluation
