#!/bin/bash
# Case 9 (TP=2) DRAM KV 缓存命中率测试矩阵 (EvalScope)
#
# 用例矩阵: CASES 数组每条定义 name,并发,输入长度,输出token,期望命中率,请求数
# 流程(每用例): populate(灌前缀KV) -> [flush(脏数据冲刷HBM, 可选)] -> verify(统计命中率)
#   flush 关闭时, 前一用例的 populate/verify 本身就是对 HBM 的冲刷
#
# Usage: bash hitrate-test.sh
#   DRY_RUN=1 bash hitrate-test.sh   # 回显命令，仍会等待并初始化汇总文件

set -euo pipefail
cd "$(dirname "$0")"

# ===== 用户配置区 =====
# 服务环境 (按实际部署修改)
ENDPOINT=http://192.168.255.85:8000/v1/chat/completions
MODEL=deepseek-14b
TOKENIZER=/workspaces/modelscope-yrcache/modelscope/deepseek-ai/DeepSeek-R1-Distill-Qwen-14B

# 每条用例格式: name,parallel,prompt_len,out_tokens,hit_pct,number,prefix_count (逗号分隔)
#   name         用例描述(如 small/large/xlarge), 用于日志、结果目录名和汇总表
#   parallel     并发度
#   prompt_len   请求总输入长度(token)
#   out_tokens   输出token数(取 min=out*0.8, max=out)
#   hit_pct      期望命中率(%), 自动换算 prefix_len
#   number       请求数
#   prefix_count 前缀池大小(可选, 缺省 = number; 每条请求用前缀池第 i%prefix_count 条,
#                =number 时每请求独占一条前缀, =1 时全部共享一条)
CASES=(
  "large,16,16000,200,60,32"
)

CHUNK_SIZE=256            # YRCache chunk 大小, prefix_len 向下取整到它的倍数 (整块命中)

# flush(脏数据冲刷) 独立定义 + 全局开关
FLUSH_ENABLED=1          # 0=关闭(连续运行用例时, 前一用例的 populate 本身就是冲刷)
FLUSH_PARALLEL=10
FLUSH_PROMPT=8192       # 随机冲刷请求的输入长度，按 GPU KV 容量调整请求数
FLUSH_NUMBER=44
FLUSH_SEED=1234          # 固定flush的seed ，加快速度，以及减少数据量；如果需要每次都使用不同的种子，设置为0

RUN_MODE=interleaved      # interleaved: 每 case 内 populate->[flush]->verify 交错执行 (默认)
                         # two_phase:   全部 case 依序 populate 完成后, 再依序 verify
                         #   (适合 FLUSH_ENABLED=0: 后续 case 的 populate 天然冲刷了
                         #    前面 case 驻留 HBM 的 KV, verify 检查后端 DRAM 命中)

VERIFY_ROUNDS=1          # 每个用例 verify 轮数(每轮换尾段offset)
SEED_BASE=5700           # 用例 i 的 seed = SEED_BASE + i (保证各用例前缀池互不相同)
OFFSET_BASE=4321         # 非CHUNK_SIZE倍数, 尾段offset按此基数全局递增

# ===== 固定环境 =====
RESULTS=./results
DRY_RUN=${DRY_RUN:-0}
SUMMARY_FILE="$RESULTS/matrix-summary.txt"
CSV_FILE="$RESULTS/matrix-summary.csv"
CSV_HEADER="case_id,name,phase,round,parallel,prompt_len,out_tokens,number,expected_hit_rate_pct,actual_hit_rate_pct,output_tok_s,total_tok_s,avg_ttft_ms,avg_tpot_ms,avg_latency_s,avg_output_tokens,spec_accept_pct,spec_accept_len"
OFFSET_COUNTER=0

# 统一执行入口: DRY_RUN=1 时只回显命令
run() {
    if [[ "$DRY_RUN" == "1" ]]; then
        echo "[DRY_RUN] evalscope perf $*"
    else
        evalscope perf "$@"
    fi
}

# 预埋数据: 每条请求按 i%prefix_count 取前缀 + 唯一 tail_len 尾段, KV 写入后端 DRAM
populate() {
    local seed=$1 prefix_len=$2 tail_len=$3 parallel=$4 number=$5 out_tokens=$6 outdir=$7 pcount=$8
    run --url "$ENDPOINT" --model "$MODEL" --api openai --dataset random \
        --tokenizer-path "$TOKENIZER" \
        --parallel "$parallel" --number "$number" \
        --max-tokens "$out_tokens" --min-tokens $(( out_tokens * 8 / 10 )) \
        --seed "$seed" --dataset-offset 0 \
        --prefix-length "$prefix_len" --prefix-count "$pcount" \
        --min-prompt-length "$tail_len" --max-prompt-length $(( tail_len + 20 ))  \
        --outputs-dir "$outdir"
}

# 脏数据冲刷HBM: 全随机 prompt, 随机种子
flush() {
    local seed=$1
    run --url "$ENDPOINT" --model "$MODEL" --api openai --dataset random \
        --tokenizer-path "$TOKENIZER" \
        --parallel "$FLUSH_PARALLEL" --number "$FLUSH_NUMBER" \
        --max-tokens 200 --min-tokens 160 \
        --seed "$seed" --dataset-offset 0 \
        --min-prompt-length "$FLUSH_PROMPT" --max-prompt-length "$FLUSH_PROMPT" \
        --outputs-dir "$RESULTS/matrix-flush-seed$seed"
}

# 复验: 同seed同前缀, 尾段offset换新 => 只命中前缀
verify() {
    local seed=$1 prefix_len=$2 tail_len=$3 parallel=$4 number=$5 out_tokens=$6 offset=$7 outdir=$8 pcount=$9
    run --url "$ENDPOINT" --model "$MODEL" --api openai --dataset random \
        --tokenizer-path "$TOKENIZER" \
        --parallel "$parallel" --number "$number" \
        --max-tokens "$out_tokens" --min-tokens $(( out_tokens * 8 / 10 )) \
        --seed "$seed" --dataset-offset "$offset" \
        --prefix-length "$prefix_len" --prefix-count "$pcount" \
        --min-prompt-length "$tail_len" --max-prompt-length $(( tail_len + 20 )) \
        --outputs-dir "$outdir"
}

# 定位某次 evalscope 运行的 benchmark_summary.json
# evalscope 输出结构: <outputs-dir>/<timestamp>/<MODEL>/parallel_P_number_N/benchmark_summary.json
find_summary_json() {
    local outdir=$1
    find "$outdir" -type f -name benchmark_summary.json -print 2>/dev/null | sort | tail -1 || true
}

# 按 CSV 列顺序读取指标，缺失值和命中率哨兵 -1 留空。
read_summary_metrics() {
    python3 - "$1" <<'PYTHON'
import json
import math
import sys

with open(sys.argv[1], encoding="utf-8") as report:
    summary = json.load(report)

def metric(key):
    value = summary.get(key)
    if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value):
        return value
    return None

hit_rate = metric("KV Cache Hit Rate (%)")
accept_rate = metric("Spec. Accept Rate")
accept_length = metric("Avg Decoded Tok/Iter")
values = [
    hit_rate if hit_rate != -1 else None,
    metric("Output Throughput (tok/s)"),
    metric("Total Throughput (tok/s)"),
    metric("Avg TTFT (ms)"),
    metric("Avg TPOT (ms)"),
    metric("Avg Latency (s)"),
    metric("Avg Output Tokens"),
    f"{accept_rate * 100:.1f}" if accept_rate is not None else None,
    f"{accept_length:.2f}" if accept_length is not None else None,
]
print(",".join("" if value is None else str(value) for value in values))
PYTHON
}

# 每次 populate 或 verify 写一行，只有 verify 填写期望命中率。
emit_row() {
    local case_id=$1 name=$2 phase=$3 round=$4 parallel=$5 prompt_len=$6 out_tokens=$7 number=$8
    local outdir=$9 expect_pct=${10}
    local summary_json metrics
    summary_json=$(find_summary_json "$outdir")
    if [[ -z "$summary_json" ]] || ! metrics=$(read_summary_metrics "$summary_json" 2>/dev/null); then
        printf 'WARN: 无法读取 %s 下的 benchmark_summary.json，指标列留空\n' "$outdir" >&2
        metrics=',,,,,,,,'
    fi
    if [[ -n "$expect_pct" ]]; then
        printf '%-10s expect=%-5s actual=%-5s\n' "$case_id" "$expect_pct" "${metrics%%,*}" |
            tee -a "$SUMMARY_FILE"
    fi
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
        "$case_id" "$name" "$phase" "$round" "$parallel" "$prompt_len" "$out_tokens" "$number" \
        "$expect_pct" "$metrics" >> "$CSV_FILE"
}

main() {
    local case_idx=0 name parallel prompt_len out_tokens hit_pct number pcount prefix_len
    local run_results="$RESULTS" outdir
    mkdir -p "$RESULTS"
    if [[ "$DRY_RUN" != "1" ]]; then
        # 每次运行写入独立目录，缺少报告时不会读到上次运行的指标。
        run_results=$(mktemp -d "$RESULTS/run-XXXXXX")
    fi
    : > "$SUMMARY_FILE"
    echo "$CSV_HEADER" > "$CSV_FILE"
    echo "case      expect  actual" | tee -a "$SUMMARY_FILE"

    # ---- 阶段0: 解析全部 case, 存入并行数组 ----
    local -a C_ID C_NAME C_PAR C_PROMPT C_OUT C_NUM C_PCOUNT C_PREFIX C_TAIL C_SEED C_EXPECT
    for case in "${CASES[@]}"; do
        IFS=',' read -r name parallel prompt_len out_tokens hit_pct number pcount <<< "$case"
        if [[ -z "$name" || -z "$parallel" || -z "$prompt_len" || -z "$out_tokens" || -z "$hit_pct" || -z "$number" ]]; then
            echo "ERROR: case '$case' 需要6-7个字段: name,parallel,prompt_len,out_tokens,hit_pct,number[,prefix_count]" >&2
            exit 1
        fi
        pcount=${pcount:-$number}   # prefix_count 缺省 = number (每请求独占一条前缀)
        prefix_len=$(( (prompt_len * hit_pct / 100) / CHUNK_SIZE * CHUNK_SIZE ))
        C_ID+=("$(printf '%s-%02d' "$name" "$case_idx")")
        C_NAME+=("$name"); C_PAR+=("$parallel"); C_PROMPT+=("$prompt_len")
        C_OUT+=("$out_tokens"); C_NUM+=("$number"); C_PCOUNT+=("$pcount")
        C_PREFIX+=("$prefix_len"); C_TAIL+=("$(( prompt_len - prefix_len ))")
        C_SEED+=("$(( SEED_BASE + case_idx ))")
        C_EXPECT+=("$(awk -v p="$prefix_len" -v t="$prompt_len" 'BEGIN{printf "%.1f", p*100/t}')")
        echo "===== Case [${C_ID[$case_idx]}]: parallel=$parallel prompt=$prompt_len out=$out_tokens hit=$hit_pct% number=$number prefix_count=$pcount ====="
        echo "       prefix_len=$prefix_len tail_len=$(( prompt_len - prefix_len )) seed=$(( SEED_BASE + case_idx ))"
        case_idx=$(( case_idx + 1 ))
    done

    # ---- 阶段1: populate (两种模式都先按 case 顺序灌数据) ----
    local i
    for i in "${!C_ID[@]}"; do
        outdir="$run_results/matrix-${C_ID[$i]}-populate"
        populate "${C_SEED[$i]}" "${C_PREFIX[$i]}" "${C_TAIL[$i]}" "${C_PAR[$i]}" \
                 "${C_NUM[$i]}" "${C_OUT[$i]}" "$outdir" "${C_PCOUNT[$i]}"
        if [[ "$DRY_RUN" != "1" ]]; then
            emit_row "${C_ID[$i]}" "${C_NAME[$i]}" populate 0 "${C_PAR[$i]}" "${C_PROMPT[$i]}" \
                     "${C_OUT[$i]}" "${C_NUM[$i]}" "$outdir" ""
        fi
        # interleaved 模式: 立即进入该 case 的 verify; two_phase 模式: 继续 populate 下一个
        if [[ "$RUN_MODE" == "interleaved" ]]; then
            sleep 30   # 等待 KV 写入后端内存
            verify_case "$i" "$run_results"
        else
            sleep 30
        fi
    done

    # ---- 阶段2: verify ----
    # interleaved 已在上面逐 case 执行; two_phase 在此统一按 case 顺序执行
    if [[ "$RUN_MODE" == "two_phase" ]]; then
        for i in "${!C_ID[@]}"; do
            verify_case "$i" "$run_results"
        done
    fi
    echo "===== 汇总已写入 $SUMMARY_FILE 与 $CSV_FILE ====="
}

# 单个 case 的 verify 循环 (含可选 flush), 供两种模式复用
verify_case() {
    local i=$1 run_results=$2 round offset fseed outdir
    for round in $(seq 1 "$VERIFY_ROUNDS"); do
        if [[ "$FLUSH_ENABLED" == "1" ]]; then
            fseed=$(( (RANDOM % 55536) + 10000 ))
            if [[ $FLUSH_SEED -gt 0 ]];then
                fseed=$FLUSH_SEED
            fi
            echo "----- [${C_NAME[$i]}] round $round: flush (seed=$fseed) -----"
            flush "$fseed"
            sleep 30
        fi
        OFFSET_COUNTER=$(( OFFSET_COUNTER + 1 ))
        offset=$(( OFFSET_BASE * OFFSET_COUNTER ))
        outdir="$run_results/matrix-${C_ID[$i]}-verify-offset$offset"
        echo "----- [${C_NAME[$i]}] round $round: verify (offset=$offset) -----"
        verify "${C_SEED[$i]}" "${C_PREFIX[$i]}" "${C_TAIL[$i]}" "${C_PAR[$i]}" \
               "${C_NUM[$i]}" "${C_OUT[$i]}" "$offset" "$outdir" "${C_PCOUNT[$i]}"
        if [[ "$DRY_RUN" != "1" ]]; then
            emit_row "${C_ID[$i]}" "${C_NAME[$i]}" verify "$round" "${C_PAR[$i]}" "${C_PROMPT[$i]}" \
                     "${C_OUT[$i]}" "${C_NUM[$i]}" "$outdir" "${C_EXPECT[$i]}"
        fi
    done
}
main "$@"
