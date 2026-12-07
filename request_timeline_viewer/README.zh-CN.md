# Request Timeline Viewer

[English](README.en.md) | 中文

`Request Timeline Viewer` 是一个用于分析 vLLM 请求生命周期和关键时间戳的离线 HTML 工具。
它把每条请求显示为一行，并将请求、Worker Step、Scheduler 接口和 Worker 接口的时间戳
绘制在同一条相对时间轴上，便于定位排队、KV 加载、计算和请求完成等阶段的耗时。

所有解析和绘制都在浏览器本地完成，日志不会上传到服务器。

## 快速开始

1. 使用 Chrome 或 Edge 打开 `request_timeline_viewer.html`。
2. 点击“导入 JSONL”，或者把 `.jsonl` 文件拖入页面。也可以直接使用
   `examples/` 目录中的示例文件。
3. 使用时间戳复选框选择要展示的事件。
4. 在顶部导航条中拖动时间窗口，查看指定时间段。
5. 点击请求行或详情按钮，查看单个请求的完整时间线和事件信息。

页面不需要后端服务；可以直接通过浏览器打开本地 HTML 文件。

## 主要功能

- 每条请求单独一行，以全部请求中最早的到达时间作为 `0.000 s`。
- 支持请求、Worker Step、Scheduler 接口和 Worker 接口时间戳。
- 默认只显示 `请求到达`、`首 token`、`请求完成` 三个关键点，减少大文件首次渲染开销。
- 可单独勾选时间戳，也可以使用“全选”展示所有事件。
- 支持按 request ID 搜索。
- 支持按到达顺序、TTFT、生命周期和 prompt token 数排序。
- 支持时间范围框选、拖动和缩放。
- 鼠标悬停在时间点上可查看事件名称、绝对时间、相对时间和接口调用耗时。

## 时间戳分组

页面把时间戳分为三栏，每组使用独立的编号和颜色。同一个时间位置上的标记允许重叠，
对应的数字会从时间点所在位置向上排列。

### 请求与 Worker Step

蓝色标记，展示请求自身的生命周期，以及 vLLM Worker 在请求执行期间各处理步骤的时间点。

请求级事件通常包括请求到达、预处理开始、进入等待队列、首次调度、首 token 和请求完成。
Worker Step 事件通常包括 Worker 开始、计算开始、Forward 开始和结束、Sampling、
计算结束以及 Worker 结束。通过这一栏可以观察请求在队列和引擎中的流转，
以及多个 Worker Step 之间的执行顺序和间隔。

### Scheduler 接口

橙色标记，展示 Scheduler 侧调用外部 KV Connector 的接口时间点，例如
`on_new_request`、`get_num_new_matched_tokens`、`update_state_after_alloc`、
`build_connector_meta` 和 `request_finished`。

其中 `get_num_new_matched_tokens` 还会区分 prefetch 触发和 prefetch 完成等事件。
这一栏主要用于分析调度阶段的 KV 查询、prefetch、元数据构建以及请求生命周期回调的耗时。

### Worker 接口

绿色标记，展示 Worker 侧调用外部 KV Connector 的接口时间点，例如
`bind_connector_metadata`、`start_load_kv`、`wait_for_save` 和 `get_finished`。

`start_load_kv` 会区分是否实际触发 RETRIEVE，`get_finished` 会区分是否感知到 RETRIEVE 完成。
这一栏主要用于分析 KV 数据加载、保存、完成状态轮询，以及外部 KV 加载对请求执行的影响。


## 大文件说明

- JSONL 文件需要由浏览器完整读取并解析，文件越大，解析时间越长。
- 首次打开默认只绘制请求到达、首 token 和请求完成，避免立即构造全部时间戳标记导致加载时间长。
- 勾选更多时间戳后，页面需要额外构建时间；数据量较大时可以只选择当前分析所需的事件。
- 建议单个文件控制在30 MB 以内，并使用最新版 Chrome 或 Edge。

## 文件

```text
request_timeline_viewer/
  request_timeline_viewer.html
  README.zh-CN.md
  README.en.md
  examples/
    *.jsonl
```

`examples/` 目录用于存放请求 trace 示例文件，便于直接打开工具进行验证和分析。

`request_timeline_viewer.html` 是完整的单文件应用，不依赖外部 JavaScript、CSS 或网络资源。
