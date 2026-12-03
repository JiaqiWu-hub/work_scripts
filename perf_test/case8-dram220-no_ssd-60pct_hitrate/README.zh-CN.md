# Case 8 · TP=1 · 220 GiB DRAM · 目标 60% KV 缓存命中率测试

[English](README.md) | 中文 | [Case 9 (TP=2)](../case9-tp2-dram220-no_ssd-60pct_hitrate/README.zh-CN.md)

比较 LMCache 和 YRCache 在 TP=1、关闭 SSD KV 缓存时的性能。两个后端分开运行。一次 EvalScope 压测依次填充后端 DRAM 中的前缀 KV、发送随机请求冲刷 GPU KV 缓存，再重放相同前缀验证命中率并测量性能。保持同一实例运行至验证完成。

## 负载和配置

| 项目 | 默认值 |
| --- | --- |
| 压测场景 | `evalscope/hitrate-test.sh` 中的 `large` |
| 预埋和验证 | 每阶段 32 个请求，并发 3 |
| 输入长度 | 每请求配置 16,000 tokens |
| 输出长度 | 160 到 200 tokens |
| 前缀目标命中率 | 对齐前 60% |
| 报告使用的期望命中率 | 对齐后 59.2% |
| 验证轮数 | 1 |
| 启动脚本使用的 GPU | GPU 0 |
| 冲刷负载 | `FLUSH_NUMBER=10`，`FLUSH_PARALLEL=10`，8,192 tokens 的随机输入 |
| LMCache L1 容量 | `--l1-size-gb 220` |
| YRCache CPU 缓存配置 | `max_cpu_memory_size: 232`，`reserve_memory_size: 12` |

脚本将 9,600 tokens 的目标前缀按 256 tokens 的 chunk 向下对齐至 9,472 tokens。预埋和验证复用同一组前缀，各自使用不同的请求尾段。结合后端日志或指标核对实际命中层级。

LMCache 使用 DRAM L1。YRCache 开启 CPU 内存缓存，并关闭本地盘和共享存储缓存。YRCache 启动脚本显式关闭 vLLM 前缀缓存。对比结果时记录每个后端实际生效的前缀缓存设置。

## 测试前准备

在 Linux 测试机使用包含 Case 8 的代码版本。该用例进入原仓库 `main` 后，可在新测试机上使用以下命令拉取。

```bash
git clone -b main https://github.com/liupan1111/work_scripts.git /workspaces/work_scripts-run
```

示例使用 85 机器上的 Python 环境 `/test/venv`。需要提前准备 vLLM、EvalScope、对应后端的依赖，以及 DeepSeek-R1-Distill-Qwen-14B 模型。换环境时核对以下配置。

| 项目 | 核对位置 |
| --- | --- |
| Python 环境、模型和 API | 对齐服务模型和 tokenizer，默认服务名为 `deepseek-14b`。按需调整 `evalscope/hitrate-test.sh` 中的 `ENDPOINT`、`MODEL`、`TOKENIZER`，以及启动脚本中写死的解释器和模型路径。 |
| LMCache | 启动脚本使用 `/test/venv` 中安装的 LMCache 和 vLLM。核对 `numactl` 的路径和 NUMA 节点 0 的可用内存。 |
| YRCache | 启动脚本读取 `yrcache/yrcache.yaml`。用于导出指标的 `/test/yrcache_export` 需可写。 |

每个终端先设置 `CASE_DIR`。两个后端都用 vLLM 的 8000 端口，分开运行。

```bash
CASE_DIR=/workspaces/work_scripts-run/perf_test/case8-dram220-no_ssd-60pct_hitrate
```

## 1. 执行 EvalScope 压测

两种后端的 vLLM 启动脚本都启用了 `--enable-prompt-tokens-details`，让 API 向 EvalScope 返回命中缓存的 token 数。

本用例默认使用 `FLUSH_NUMBER=10`。可根据实际可用的 GPU KV 缓存容量调整。

启动服务后，在压测终端确认模型列表包含 `deepseek-14b`。若修改了 `ENDPOINT`，同步调整就绪检查的主机和端口。执行一遍压测脚本即可完成三个阶段。

```bash
source /test/venv/bin/activate
cd "$CASE_DIR/evalscope"
curl -fsS http://192.168.255.85:8000/v1/models
bash hitrate-test.sh
deactivate
```

## 2. LMCache 测试

在终端 1 启动 LMCache 服务，保持运行至压测结束。

```bash
source /test/venv/bin/activate
cd "$CASE_DIR/lmcache"
bash start_lmcache.sh
```

等 LMCache 监听 `127.0.0.1:5555`，在终端 2 启动 vLLM。脚本在后台启动 vLLM，日志写入 `lmcache/vllm_lmcache.log`。

```bash
source /test/venv/bin/activate
cd "$CASE_DIR/lmcache"
PATH="/test/venv/bin:$PATH" bash start_lmcache_vllm.sh
```

按第 1 节运行压测。验证完成后，查询本轮启动的 vLLM 和 LMCache 进程。

```bash
ps -eo pid,ppid,args --forest | grep -E '[v]llm serve|[l]mcache server'
```

先对核对过的 vLLM 主进程 PID 执行 `kill -TERM`，等待 worker 退出，再停止本轮 LMCache 服务进程。两个服务都退出后，在各自终端执行 `deactivate`。

## 3. YRCache 测试

等待 LMCache 释放 GPU 和 8000 端口后，启动集成 `YRCacheConnector` 的 vLLM。脚本在后台启动 vLLM，日志写入 `yrcache/vllm_yrcache.log`。

```bash
source /test/venv/bin/activate
cd "$CASE_DIR/yrcache"
mkdir -p /test/yrcache_export
bash start_yrcache_vllm_1_9.sh
```

按第 1 节运行压测。验证完成后，按第 2 节的查询方式核对本轮 vLLM 主进程，对其 PID 执行 `kill -TERM`，等待 worker 退出并在服务终端执行 `deactivate`。

## 查看结果

脚本生成 `evalscope/results/matrix-summary.txt`、`evalscope/results/matrix-summary.csv`，各阶段的 EvalScope 报告也保存在 `evalscope/results/` 下。对比相同配置下 `verify` 行的 TTFT、TPOT、延迟和吞吐量。两份汇总文件每次运行都会覆盖，下一轮开始前按用例和后端保存汇总及对应的服务日志。

每次运行的预埋和验证报告保存在 `evalscope/results/run-*` 下。CSV 用 `case_id` 关联两个阶段，验证行填写 `expected_hit_rate_pct`。脚本从 EvalScope 的 `benchmark_summary.json` 读取 `actual_hit_rate_pct`、性能指标和可用的推测解码指标。实际命中率缺失时留空。结合后端日志或指标核对 DRAM 命中。
