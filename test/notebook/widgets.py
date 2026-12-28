"""Optional live protocol check. Run from an environment with this Cropbox checkout:
python /path/to/test/notebook/widgets.py <IJulia-kernelspec-name>
"""
import sys
from time import monotonic

from jupyter_client.manager import start_new_kernel

kernel, client = start_new_kernel(kernel_name=sys.argv[1], startup_timeout=90)


def receive(kind, matches=lambda msg: True):
    deadline = monotonic() + 180
    while True:
        msg = client.get_iopub_msg(timeout=max(0, deadline - monotonic()))
        if msg["msg_type"] == "error":
            raise AssertionError(msg["content"]["evalue"])
        if msg["msg_type"] == kind and matches(msg):
            return msg


def send(comm, method, **data):
    content = {"comm_id": comm, "data": {"method": method, **data}}
    msg = client.session.msg("comm_msg", content)
    client.shell_channel.send(msg)
    return msg["header"]["msg_id"]


try:
    client.execute("using Cropbox; manipulate(c -> 2 * c[Symbol(0)][:n]; parameters = :0 => :n => 1:5)")
    data = receive("execute_result")["content"]["data"]
    root = data["application/vnd.jupyter.widget-view+json"]["model_id"]
    send(root, "update", state={"_view_count": 1})
    models = {}
    while len(models) < 2:
        comm = receive("comm_open")["content"]
        models[comm["data"]["state"]["_model_name"]] = comm["comm_id"]
    slider = models["SelectionSliderModel"]
    send(slider, "update", state={"index": 4})
    result = receive("comm_msg", lambda m: m["content"]["comm_id"] == models["OutputModel"])
    assert result["content"]["data"]["state"]["outputs"][0]["data"]["text/plain"] == "10"

    # a reconnecting frontend must be able to match the restored state to its request
    request = send(slider, "request_state")
    reply = receive("comm_msg", lambda m: m["parent_header"].get("msg_id") == request)
    assert reply["content"]["data"]["state"]["index"] == 4
finally:
    client.stop_channels()
    kernel.shutdown_kernel(now=True)
    del client
