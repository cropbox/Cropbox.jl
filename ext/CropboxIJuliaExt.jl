module CropboxIJuliaExt

import Cropbox, IJulia
using Cropbox: Bonito

const WIDGET = "application/vnd.jupyter.widget-view+json"
const CELLS = WeakKeyDict{Bonito.Session,NTuple{3,String}}()

# older IJulia releases have the kernel but not the accessor (JuliaLang/IJulia.jl#1232)
currentkernel() = if isdefined(IJulia, :get_kernel_or_error)
    IJulia.get_kernel_or_error()
elseif isdefined(IJulia, :_default_kernel)
    IJulia._default_kernel
end

function trackcell!(scope, kernel)
    msg = kernel.execute_msg
    cell = get(msg.metadata, "cellId", nothing)
    isnothing(cell) && return
    client, execution = msg.header["session"], msg.header["msg_id"]
    # a rerun replaces this cell's old outputs, not other cells or other clients
    for (old, (c, k, e)) in collect(CELLS)
        c == client && k == cell && e != execution && close(old)
    end
    CELLS[scope] = (client, cell, execution)
    Bonito.on(_ -> delete!(CELLS, scope), scope.on_close)
end

# standard Jupyter widgets keep their state in the kernel, including on reconnect
function model!(comms, name, state; mod = "controls", version = "2.0.0", changed = (_, _) -> nothing)
    state = Dict{String,Any}(state)
    for kind in ("model", "view")
        state["_$(kind)_name"] = name * titlecase(kind)
        state["_$(kind)_module"] = "@jupyter-widgets/" * mod
        state["_$(kind)_module_version"] = version
    end
    message(state) = Dict("state" => state, "buffer_paths" => [])
    comm = IJulia.Comm(Symbol("jupyter.widget"); data = message(state), metadata = Dict("version" => "2.1.0"))
    push!(comms, comm)
    update_message(patch) = merge(Dict("method" => "update"), message(patch))
    comm.on_msg = function (msg)
        data = msg.content["data"]
        if data["method"] == "request_state"
            # on reload the manager matches the reply to this Comm request, not the last executed cell
            kernel = currentkernel()
            reply = IJulia.CommManager.msg_comm(comm, msg, "comm_msg", update_message(state))
            IJulia.send_ipython(kernel.publish[], kernel, reply)
        elseif data["method"] == "update"
            changed(state, data["state"])
        end
    end
    function update(patch)
        merge!(state, patch)
        IJulia.send_comm(comm, update_message(patch))
    end
    comm, update
end

function control!(comms, description, w, failed)
    if w isa Bonito.Checkbox
        kind, key, obs = "Checkbox", "value", w.value
        state = Dict("value" => obs[])
    else
        slider = w isa Bonito.Slider
        kind, key = slider ? "SelectionSlider" : "Dropdown", "index"
        labels = slider ? [repr(v; context = :compact => true) for v in w.values[]] : map(w.option_to_string, w.options[])
        obs = slider ? w.index : w.option_index
        state = Dict{String,Any}("index" => obs[] - 1, "_options_labels" => labels)
        slider && (state["continuous_update"] = false)
    end
    props = merge(Dict{String,Any}("description" => description), state)
    changed = function (state, patch)
        haskey(patch, key) || return
        v = patch[key]
        try
            if key == "value"
                v isa Bool && (obs[] = v)
            elseif v isa Integer && !(v isa Bool) && 0 <= v < length(labels)
                obs[] = v + 1
            end
        catch err
            err isa InterruptException && rethrow()
            failed(err)
        end
        state[key] = key == "value" ? obs[] : obs[] - 1
    end
    first(model!(comms, kind, props; changed))
end

result(x) = isnothing(x) ? [] : [Dict("output_type" => "display_data", "data" => IJulia.display_dict(x), "metadata" => IJulia.metadata(x))]

function nativeview(scope, inputs, output, kernel)
    comms = IJulia.Comm[]
    function dispose(skip = nothing)
        for c in comms
            if c !== skip && haskey(kernel.comms, c.id)
                IJulia.close_comm(c; kernel)
                delete!(kernel.comms, c.id)
            end
        end
        empty!(comms)
    end
    # only create controls when a frontend actually displays the native MIME
    function mounted(state, patch)
        n = get(patch, "_view_count", nothing)
        n isa Integer || return
        state["_view_count"] = n
        n > 0 && length(comms) == 1 || return
        value = output isa Bonito.Observable ? output[] : output
        out, send = model!(comms, "Output", Dict("outputs" => result(value)); mod = "output", version = "1.0.0")
        if output isa Bonito.Observable
            Bonito.on(scope, output) do x
                isempty(comms) || send(Dict("outputs" => result(x)))
            end
        end
        function failed(err)
            message = sprint(showerror, err)
            send(Dict("outputs" => [Dict("output_type" => "error", "ename" => string(typeof(err)), "evalue" => message, "traceback" => [message])]))
        end
        children = String[]
        for (s, k, u, w) in inputs
            desc = Cropbox.label(k, u)
            name = s == Symbol(0) ? desc : "$s: $desc"
            push!(children, "IPY_MODEL_" * control!(comms, name, w, failed).id)
        end
        push!(children, "IPY_MODEL_" * out.id)
        update(Dict("children" => children))
    end
    root, update = model!(comms, "VBox", Dict("_view_count" => 0); changed = mounted)
    root.on_close = _ -> dispose(root)
    Bonito.on(_ -> dispose(), scope.on_close)
    Dict("model_id" => root.id, "version_major" => 2, "version_minor" => 0)
end

function IJulia.display_dict(widget::Cropbox.ManipulateApp)
    kernel = currentkernel()
    isnothing(kernel) && return invoke(IJulia.display_dict, Tuple{Any}, widget)
    scope = Bonito.Session(Bonito.NoConnection(); asset_server = Bonito.NoServer())
    trackcell!(scope, kernel)
    Cropbox.MANIPULATE_SESSIONS[scope] = nothing
    inputs, output = widget.setup(scope)
    # let the frontend choose its renderer; both alternatives share one model run
    data = Dict{String,Any}("text/plain" => "Cropbox interactive output: enable Jupyter widgets or the Bonito HTML proxy.",
        WIDGET => nativeview(scope, inputs, output, kernel))
    try
        app = Cropbox.bonitoapp(s -> Cropbox.manipulatedom(s, inputs, output, true))
        data["text/html"] = sprint() do io
            fallback = Cropbox.notebookframe(io, app)
            Bonito.on(_ -> close(fallback), scope.on_close)
        end
    catch err
        err isa InterruptException && rethrow()
        @debug "Bonito HTML fallback unavailable" exception = (err, catch_backtrace())
    end
    data
end

end
