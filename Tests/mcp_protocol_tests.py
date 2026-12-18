#!/usr/bin/env python3
"""Offline protocol smoke test for the native MCP stdio executable."""
import json
import subprocess
import sys

binary = sys.argv[1]
requests = [
    {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}}},
    {"jsonrpc": "2.0", "method": "notifications/initialized"},
    {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}},
    {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "not_a_tool", "arguments": {}}},
    {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "studio_overview", "arguments": {}}},
]
input_data = "".join(json.dumps(request) + "\n" for request in requests)
process = subprocess.run([binary], input=input_data, text=True, capture_output=True, timeout=10, check=True)
answers = [json.loads(line) for line in process.stdout.splitlines()]
assert [answer["id"] for answer in answers] == [1, 2, 3, 4]
assert answers[0]["result"]["protocolVersion"] == "2025-11-25"
assert "tools" in answers[0]["result"]["capabilities"]
names = {tool["name"] for tool in answers[1]["result"]["tools"]}
assert names == {
    "studio_overview", "scene_items", "source_types", "source_options",
    "scene_create", "scene_rename", "scene_select", "source_add", "source_update",
    "source_reuse", "item_transform", "item_visibility", "item_order", "studio_undo",
    "profile_list", "profile_create", "profile_select", "profile_rename", "profile_request_removal", "display_list",
    "studio_redo", "studio_mode", "studio_take", "studio_panel", "canvas_set",
    "scene_duplicate", "scene_order", "scene_delete", "source_rename", "item_remove",
    "item_lock", "item_layout", "camera_mask", "audio_set", "filter_types",
    "filter_add", "filter_update", "filter_remove",
}, "MCP tool changes require explicit contract review"
for tool in answers[1]["result"]["tools"]:
    schema = tool["inputSchema"]
    assert schema["type"] == "object" and schema["additionalProperties"] is False
    assert set(schema["required"]) <= set(schema["properties"])
assert answers[2]["error"]["code"] == -32602
assert answers[3]["result"]["content"][0]["type"] == "text"
assert isinstance(answers[3]["result"]["isError"], bool)
print("PASS: MCP initialize, notification, tool discovery, unknown-tool rejection and app call")

# Isolate the real helper from the user's project, even if the app is running.
# A valid local reply can exceed 64 KiB when duplicated as content + structuredContent.
import os
import pathlib
import socket
import tempfile

with tempfile.TemporaryDirectory(dir="/tmp", prefix="dl-mcp-") as home, socket.socket(socket.AF_UNIX) as listener:
    path = pathlib.Path(home) / "Library/Application Support/Dante Live/agent-private/agent.sock"
    path.parent.mkdir(parents=True, mode=0o700)
    listener.bind(str(path))
    listener.listen(1)
    listener.settimeout(8)
    with subprocess.Popen([binary], env={**os.environ, "CFFIXED_USER_HOME": home},
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as helper:
        try:
            helper.stdin.write(json.dumps(requests[0]) + "\n" + json.dumps(requests[-1]) + "\n")
            helper.stdin.flush()
            with listener.accept()[0] as client:
                client.settimeout(5)
                incoming = json.loads(client.makefile("rb").readline())
                assert incoming == {"tool": "studio_overview", "arguments": {}}
                body = {"fixture": "x" * 36000}
                client.sendall((json.dumps({"ok": True, "data": body}) + "\n").encode())
            stdout, _ = helper.communicate(timeout=10)
        finally:
            if helper.poll() is None:
                helper.kill()
    responses = [json.loads(line) for line in stdout.splitlines()]
    assert [r["id"] for r in responses] == [1, 4]
    assert responses[1]["result"]["structuredContent"] == body
    assert json.loads(responses[1]["result"]["content"][0]["text"]) == body
print("PASS: MCP stdio preserves a large structured reply from an isolated socket")
