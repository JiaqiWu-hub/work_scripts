# Case 8 · TP=1 · 220 GiB DRAM · 60% target KV cache hit rate

English | [中文](README.zh-CN.md) | [Case 9 (TP=2)](../case9-tp2-dram220-no_ssd-60pct_hitrate/README.md)

Compare LMCache and YRCache using vLLM at TP=1 with SSD KV caching disabled. Run each backend separately. One EvalScope invocation populates the backend DRAM cache, sends a flush workload to evict GPU KV entries, then replays the same prefixes to verify the hit rate and measure performance. Keep the same services running until verification finishes.

## Workload and configuration

| Setting | Default |
| --- | --- |
| Workload | `large` in `evalscope/hitrate-test.sh` |
| Populate and verify | 32 requests per phase at concurrency 3 |
| Input length | 16,000 tokens configured per request |
| Output length | 160 to 200 tokens |
| Target prefix hit rate | 60% before alignment |
| Expected hit rate in the report | 59.2% after alignment |
| Verification rounds | 1 |
| GPUs in the launchers | GPU 0 |
| Flush workload | `FLUSH_NUMBER=10`, `FLUSH_PARALLEL=10`, 8,192-token random prompts |
| LMCache L1 size | `--l1-size-gb 220` |
| YRCache CPU cache limits | `max_cpu_memory_size: 232`, `reserve_memory_size: 12` |

The script aligns the 9,600-token target prefix down to 9,472 tokens in 256-token chunks. Populate and verify use the same prefixes with different request tails. Verify the observed cache tier from the backend logs or metrics.

LMCache uses DRAM L1. YRCache enables CPU memory caching and disables local disk and shared storage caching. The YRCache launcher explicitly disables vLLM prefix caching. Record the effective prefix-caching setting for each backend when comparing runs.

## Prepare the test host

Use a checkout containing Case 8. For a fresh checkout once this case is available on the original repository's `main` branch, run the following on the Linux host.

```bash
git clone -b main https://github.com/liupan1111/work_scripts.git /workspaces/work_scripts-run
```

The examples use the Python environment at `/test/venv` on host 85. Prepare vLLM, EvalScope, the backend packages, and DeepSeek-R1-Distill-Qwen-14B. For another host, check these settings before running the benchmark.

| Item | Where to check |
| --- | --- |
| Environment, model, and API | Match the service model and tokenizer. The service name is `deepseek-14b`. Update `ENDPOINT`, `MODEL`, and `TOKENIZER` in `evalscope/hitrate-test.sh` and the hard-coded Python and model paths in the launchers as needed. |
| LMCache | The launchers use the LMCache and vLLM packages installed in `/test/venv`. Check the `numactl` path and memory available on NUMA node 0. |
| YRCache | The launcher reads `yrcache/yrcache.yaml`. Provide a writable `/test/yrcache_export` directory for metrics. |

Set `CASE_DIR` in each terminal. Start one backend at a time because both use vLLM port 8000.

```bash
CASE_DIR=/workspaces/work_scripts-run/perf_test/case8-dram220-no_ssd-60pct_hitrate
```

## 1. Run the EvalScope workload

Both vLLM launchers enable `--enable-prompt-tokens-details` so the API can report the cached token count to EvalScope.

This case uses `FLUSH_NUMBER=10` by default. Adjust it if the available GPU KV cache capacity differs.

After starting the backend, use the client terminal to check that the model list includes `deepseek-14b`. Use the host and port from `ENDPOINT` if they differ from the example. Run the workload once.

```bash
source /test/venv/bin/activate
cd "$CASE_DIR/evalscope"
curl -fsS http://192.168.255.85:8000/v1/models
bash hitrate-test.sh
deactivate
```

## 2. LMCache test

Start the LMCache server in terminal 1. Keep it running while the workload executes.

```bash
source /test/venv/bin/activate
cd "$CASE_DIR/lmcache"
bash start_lmcache.sh
```

Wait for LMCache to listen on `127.0.0.1:5555`. In terminal 2, start vLLM. The launcher starts it in the background and writes `lmcache/vllm_lmcache.log`.

```bash
source /test/venv/bin/activate
cd "$CASE_DIR/lmcache"
PATH="/test/venv/bin:$PATH" bash start_lmcache_vllm.sh
```

Run the workload from section 1. When verification finishes, use the process list to identify the vLLM and LMCache instance started for this run.

```bash
ps -eo pid,ppid,args --forest | grep -E '[v]llm serve|[l]mcache server'
```

Send `kill -TERM` to the confirmed vLLM main PID first. After its workers exit, send `kill -TERM` to the confirmed LMCache server PID. Run `deactivate` in the service terminals after both services exit.

## 3. YRCache test

After LMCache releases GPU resources and port 8000, start vLLM with `YRCacheConnector`. The launcher runs vLLM in the background and writes `yrcache/vllm_yrcache.log`.

```bash
source /test/venv/bin/activate
cd "$CASE_DIR/yrcache"
mkdir -p /test/yrcache_export
bash start_yrcache_vllm_1_9.sh
```

Run the workload from section 1. After verification, use the process listing from section 2 to identify the vLLM main PID for this run. Send `kill -TERM` to that PID, wait for its workers to exit, and run `deactivate` in the service terminal.

## Read the results

The script writes `evalscope/results/matrix-summary.txt`, `evalscope/results/matrix-summary.csv`, and the EvalScope phase reports under `evalscope/results/`. Use the `verify` rows to compare TTFT, TPOT, latency, and throughput for matching runs. The script overwrites the two summary files on each invocation. Save them and the corresponding service log by case and backend before the next run.

Each run stores its populate and verify reports under `evalscope/results/run-*`. The CSV links the two phases by `case_id` and fills `expected_hit_rate_pct` on verify rows. The script reads `actual_hit_rate_pct`, performance metrics, and available speculative decoding metrics from EvalScope's `benchmark_summary.json`. An unavailable hit rate is blank. Use backend logs or metrics to confirm DRAM hits.
