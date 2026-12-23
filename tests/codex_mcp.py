"""Run the installed Codex MCP client against the test workspace, without a model turn."""
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def rpc(method, params, request_id):
    message = {"method": method, "params": params}
    if request_id is not None:
        message["id"] = request_id
    client.stdin.write(json.dumps(message) + "\n")
    client.stdin.flush()
    if request_id is None:
        return
    for line in client.stdout:
        reply = json.loads(line)
        if reply.get("id") == request_id:
            assert "result" in reply, reply.get("error")
            return reply["result"]
    raise RuntimeError("Codex disconnected")


def tool(name, args, request_id):
    result = rpc("mcpServer/tool/call", {"threadId": thread, "server": "foxium",
                 "tool": name, "arguments": args}, request_id)
    assert not result.get("isError"), result
    return json.loads(result["content"][0]["text"])


with tempfile.TemporaryDirectory() as home:
    env = {key: os.environ[key] for key in ("PATH", "FOXIUM_SOCKET", "FOXIUM_TOKEN")}
    env.update(CODEX_HOME=home, HOME=home)
    Path(home, "config.toml").write_text(f"""
[mcp_servers.foxium]
command = {json.dumps(str(Path(sys.argv[1]).resolve()))}
env_vars = ["FOXIUM_SOCKET", "FOXIUM_TOKEN"]
""")
    client = subprocess.Popen(["codex", "app-server"], cwd=home, env=env,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    try:
        rpc("initialize", {"clientInfo": {"name": "foxium", "version": "1"},
                           "capabilities": {"experimentalApi": True}}, 1)
        rpc("initialized", {}, None)
        thread = rpc("thread/start", {"ephemeral": True, "cwd": home}, 2)["thread"]["id"]
        state = tool("get_document_summary", {}, 3)
        doc = state["documentId"]
        operations = json.loads(Path("tests/plate.json").read_text())
        proposal = tool("propose_design", dict(documentId=doc, baseRevision=state["revision"],
                        requestId="codex-preview", operations=operations), 4)
        assert proposal["status"] == "pending_approval"
        assert abs(proposal["measurements"][0]["volumeMm3"] - (40000 - 360 * math.pi)) < 0.04
        result = tool("discard_plan", dict(documentId=doc, planId=proposal["planId"]), 5)
        assert result["status"] == "discarded"
        assert tool("get_document_summary", {}, 6) == state
        for index, (kind, expected) in enumerate([("union", 36000), ("intersect", 12000)]):
            steps = [
                dict(type="create_box", widthMm=60, lengthMm=40, heightMm=10, resultRef="a"),
                dict(type="transform", target="a", dxMm=30, dyMm=0, dzMm=0, axis="Z",
                     degrees=180, copy=True, resultRef="b"),
                dict(type=kind, target="a", tool="b"),
            ]
            plan = tool("propose_design", dict(documentId=doc, baseRevision=state["revision"],
                        requestId=kind, operations=steps), 7 + 2*index)
            assert abs(plan["measurements"][0]["volumeMm3"] - expected) < 0.01
            result = tool("discard_plan", dict(documentId=doc, planId=plan["planId"]), 8 + 2*index)
            assert result["status"] == "discarded"
        details = [
            dict(type="fillet", edgeNumber=1, radiusMm=1),
            dict(type="chamfer", allEdges=True, distanceMm=1),
            dict(type="shell", faceNumber=6, thicknessMm=2),
        ]
        for index, detail in enumerate(details):
            steps = [dict(type="create_box", widthMm=60, lengthMm=40, heightMm=10, resultRef="a"),
                     dict(target="a", **detail)]
            plan = tool("propose_design", dict(documentId=doc, baseRevision=state["revision"],
                        requestId=detail["type"], operations=steps), 11 + 2*index)
            volume = plan["measurements"][0]["volumeMm3"]
            assert 0 < volume < 24000 and plan["status"] == "pending_approval"
            if detail["type"] == "shell":
                assert abs(volume - 7872) < 0.03
            result = tool("discard_plan", dict(documentId=doc, planId=plan["planId"]), 12 + 2*index)
            assert result["status"] == "discarded"
        steps = [
            dict(type="create_polygon", plane="XY", resultRef="outline",
                 pointsMm=[[0,0], [60,0], [60,10], [20,10], [20,40], [0,40]]),
            dict(type="extrude", target="outline", heightMm=5),
        ]
        plan = tool("propose_design", dict(documentId=doc, baseRevision=state["revision"],
                    requestId="bracket", operations=steps), 17)
        assert abs(plan["measurements"][0]["volumeMm3"] - 6000) < 0.01
        assert tool("discard_plan", dict(documentId=doc, planId=plan["planId"]), 18)["status"] == "discarded"
        print("Codex MCP client, plate, transform, booleans, details, polygon and cancellation passed.")
    finally:
        client.stdin.close()
        try:
            client.wait(timeout=5)
        except subprocess.TimeoutExpired:
            client.kill()
            client.wait()
