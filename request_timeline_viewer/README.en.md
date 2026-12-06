# Request Timeline Viewer

English | [中文](README.zh-CN.md)

`Request Timeline Viewer` is an offline HTML tool for analyzing the vLLM request lifecycle
and key timestamps. It displays each request as a row and plots request, Worker Step,
Scheduler interface, and Worker interface timestamps on the same relative timeline,
making it easier to identify time spent in queuing, KV loading, computation, and request
completion.

All parsing and rendering are performed locally in the browser. Logs are never uploaded
to a server.

## Quick Start

1. Open `request_timeline_viewer.html` in Chrome or Edge.
2. Click "导入 JSONL", or drag a `.jsonl` file into the page. You can also use the sample
   files under `examples/`.
3. Use the timestamp checkboxes to select the events to display.
4. Drag the time window in the top navigator to inspect a specific time range.
5. Click a request row or the details button to view the full timeline and event
   information for a single request.

The page does not require a backend service. The local HTML file can be opened directly
in a browser.

## Main Features

- Each request is shown on a separate row, with the earliest arrival time among all
  requests defined as `0.000 s`.
- Supports timestamps from requests, Worker Steps, Scheduler interfaces, and Worker
  interfaces.
- By default, only `Request Arrival`, `First Token`, and `Request Finished` are shown to
  reduce the initial rendering cost for large files.
- Timestamps can be selected individually, or all events can be shown with "Select All".
- Supports searching by request ID.
- Supports sorting by arrival order, TTFT, request lifetime, and prompt token count.
- Supports time-range selection, dragging, and zooming.
- Hovering over a timestamp shows the event name, absolute time, relative time, and
  interface call duration.

## Timestamp Groups

The page groups timestamps into three sections. Each section uses its own numbering and
color. Markers at the same time position may overlap, and their numbers are stacked
upward from the timestamp point.

### Request and Worker Step

Blue markers show the lifecycle of the request itself and the time points of the vLLM
Worker processing steps while the request is executing.

Request-level events usually include request arrival, frontend preprocessing start,
queue entry, first scheduling, first token, and request completion. Worker Step events
usually include Worker start, computation start, forward start and end, sampling,
computation end, and Worker end. This section helps show how a request flows through the
queue and engine, as well as the execution order and gaps between multiple Worker Steps.

### Scheduler Interface

Orange markers show when the Scheduler side calls external KV Connector interfaces, such
as `on_new_request`, `get_num_new_matched_tokens`, `update_state_after_alloc`,
`build_connector_meta`, and `request_finished`.

For `get_num_new_matched_tokens`, the viewer also distinguishes prefetch-triggered and
prefetch-completed events. This section is mainly used to analyze KV lookup, prefetch,
metadata construction, and request lifecycle callbacks during scheduling.

### Worker Interface

Green markers show when the Worker side calls external KV Connector interfaces, such as
`bind_connector_metadata`, `start_load_kv`, `wait_for_save`, and `get_finished`.

For `start_load_kv`, the viewer distinguishes whether RETRIEVE was actually triggered.
For `get_finished`, it distinguishes whether completion of RETRIEVE was observed. This
section is mainly used to analyze KV data loading, saving, completion polling, and the
impact of external KV loading on request execution.

## Large Files

- The browser must read and parse the entire JSONL file. Larger files take longer to
  parse.
- The first render shows only request arrival, first token, and request completion by
  default, avoiding the cost of immediately constructing all timestamp markers.
- Selecting more timestamps requires additional event construction. For large datasets,
  select only the events needed for the current analysis.
- Keep individual files below 30 MB when possible, and use the latest version of Chrome
  or Edge.

## Files

```text
request_timeline_viewer/
  request_timeline_viewer.html
  README.zh-CN.md
  README.en.md
  examples/
    *.jsonl
```

The `examples/` directory contains sample request traces for validating and exploring the
viewer.

`request_timeline_viewer.html` is a complete single-file application with no external
JavaScript, CSS, or network dependencies.
