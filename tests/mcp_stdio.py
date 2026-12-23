"""Exercise the negotiated stdio protocol and the running app test session."""
import json
import os
import select
import subprocess
import sys

helper = subprocess.Popen([sys.argv[1]], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
def send(message):
    helper.stdin.write(json.dumps({"jsonrpc": "2.0", **message}).encode() + b"\n")
    helper.stdin.flush()

def call(method, params, request_id):
    send({"method": method, "params": params, "id": request_id})
    assert select.select([helper.stdout], [], [], 15)[0], f"Timed out: {method}"
    reply = json.loads(helper.stdout.readline())
    assert reply["id"] == request_id and "error" not in reply, reply
    return reply["result"]

try:
    handshake = call("initialize", {"protocolVersion": "2025-11-25",
                     "capabilities": {}, "clientInfo": {"name": "foxium-check", "version": "1"}}, 1)
    assert handshake["protocolVersion"] == "2025-11-25", handshake
    send({"method": "notifications/initialized"})
    listing = call("tools/list", {}, 2)
    assert {"echo", "get_document_summary", "propose_design"} <= {tool["name"] for tool in listing["tools"]}
    echo = call("tools/call", {"name": "echo", "arguments": {"message": "placa"}}, 3)
    assert echo["content"][0]["text"] == "placa", echo
    summary = call("tools/call", {"name": "get_document_summary", "arguments": {}}, 4)
    assert not summary.get("isError"), summary
    state = json.loads(summary["content"][0]["text"])
    assert state["units"] == "mm" and state["revision"] == 0, state
    print("MCP stdio handshake, discovery, echo and authenticated Unix IPC passed.")
finally:
    helper.stdin.close()
    try:
        helper.wait(timeout=5)
    except subprocess.TimeoutExpired:
        helper.kill()
        helper.wait()

if os.environ.get("FOXIUM_TEST_CODEX") == "1":
    subprocess.run([sys.executable, "tests/codex_mcp.py", sys.argv[1]], check=True, timeout=60)
