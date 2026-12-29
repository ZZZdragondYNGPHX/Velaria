"""Exercise the packaged CLI and persisted story before and after relocation."""
import json
import subprocess

from bundled_examples import SCENARIO


def verify_story(app, cli, database, cwd, env, checkpoint=None):
    def run(*args, data=None):
        result = subprocess.run([cli, *args], cwd=cwd, env=env, check=True, timeout=60,
                                input=data, stdout=subprocess.PIPE, encoding="utf-8")
        return json.loads(result.stdout)

    def request(kind, action, **fields):
        payload = {"type": kind, kind: {"type": action, **fields}}
        response = run(database, data=json.dumps(payload) + "\n")
        if response["error"]:
            raise RuntimeError(response["error"])
        return response["result"]

    sample = app / "samples" / SCENARIO
    assert run("check", sample, "--json")["valid"]
    work = request("query", "inspect_scenario_package", path=str(sample.resolve()))["workId"]
    scenarios = request("query", "list_scenarios")
    assert [item["workId"] for item in scenarios] == [work]
    if checkpoint is None:
        session = request("command", "create_session", scenarioId=scenarios[0]["id"])["id"]
        original = request("query", "story", sessionId=session)
        assert original
        mark = request("command", "create_bookmark", sessionId=session, name="发行验证")
        request("command", "send_message", sessionId=session, content="开学了。", skipReply=True)
        changed = request("query", "story", sessionId=session)
        assert changed[-1]["content"] == "开学了。" and len(changed) == len(original) + 1
        return session, mark["id"], original, changed

    session, ref, original, changed = checkpoint
    assert request("query", "story", sessionId=session) == changed
    request("command", "restore_bookmark", refId=ref)
    assert request("query", "story", sessionId=session) == original
