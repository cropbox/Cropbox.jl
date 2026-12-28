import Bonito
using Bonito: DOM, CSS, Styles, @js_str

const MANIPULATE_STYLE = Styles(
    CSS("font-family" => "monospace", "font-size" => "13px", "line-height" => "1.5",
        "color" => "#4b5563", "accent-color" => "#47839c", "max-width" => "40em"),
    CSS(" label", "display" => "grid", "grid-template-columns" => "minmax(6em,25%) minmax(0,1fr)",
        "align-items" => "center", "gap" => "1em", "margin" => "0.6em 0"),
    CSS(" select", "font" => "inherit", "color" => "inherit", "background" => "transparent",
        "border" => "1px solid #d5dbe1", "border-radius" => "4px", "padding" => "0.25em 0.5em",
        "width" => "fit-content", "min-width" => "9em", "max-width" => "100%"),
    CSS(" input[type=range]", "width" => "100%", "min-width" => "0", "margin" => "0"),
    CSS(" label input[type=checkbox]", "justify-self" => "start", "transform" => "none",
        "width" => "1em", "height" => "1em", "margin" => "0", "padding" => "0", "box-shadow" => "none"),
    CSS(" label :focus-visible", "outline" => "2px solid #47839c", "outline-offset" => "2px"),
)

#TODO: remove this wrapper and session tracking once Bonito fixes notebook reloads
# and cross-kernel isolation; retest two notebooks in one JupyterLab page first.
# https://github.com/SimonDanisch/Bonito.jl/issues/123
# https://github.com/SimonDanisch/Bonito.jl/pull/423
struct ManipulateApp{F}
    setup::F
end

const MANIPULATE_SESSIONS = WeakKeyDict{Bonito.Session,Nothing}()

notebookbase(servers, pid) = begin
    servers = something(servers, ())
    i = findfirst(s -> string(get(s, "pid", nothing)) == pid, servers)
    if isnothing(i)
        bases = unique(s["base_url"] for s in servers)
        length(bases) == 1 || throw(ArgumentError("Cannot identify this Jupyter server's base URL. Set Bonito.configure_server!(proxy_url = ...) for this kernel."))
        only(bases)
    else
        servers[i]["base_url"]
    end
end

notebookconnection(proxy = Bonito.find_proxy_in_environment()) = begin
    if proxy === Bonito.jupyterlab_proxy_url && isempty(get(ENV, "BONITO_JUPYTER_REMOTE_HOST", ""))
        # Keep the browser's origin, not the kernel's IP or the server's internal port.
        base = get(ENV, "JUPYTERHUB_SERVICE_PREFIX") do
            notebookbase(Bonito.jupyter_running_servers(), get(ENV, "JPY_PARENT_PID", ""))
        end
        # let the OS choose a free port for the default notebook listener
        previous = Bonito.GLOBAL_SERVER[]
        B = Bonito.SERVER_CONFIGURATION
        port = B.listen_port[]
        server = Bonito.singleton_server(;
            listen_url = isnothing(previous) ? "127.0.0.1" : previous.url,
            listen_port = isnothing(B.listen_url[]) && port == 9384 ? 0 : port)
        server.proxy_url = string(rstrip(base, '/'), "/proxy/", server.port)
        return Bonito.WebSocketConnection(server)
    end
    Bonito.WebSocketConnection(Bonito.get_server(proxy))
end

notebookcontrols(session, controls) = begin
    hint = DOM.small("Waiting for Julia. If this persists, check that the kernel is running. In the Jupyter server environment, run ",
        DOM.code("jupyter server extension list"), " and check that jupyter_server_proxy is enabled. ",
        "If it is not installed, run ", DOM.code("python -m pip install jupyter-server-proxy"), " there. ",
        "Alternatively, enable the standard JupyterLab widget manager (jupyterlab_widgets). Restart Jupyter and rerun this cell.";
        role = "status", hidden = session.on_open)
    DOM.div(hint, DOM.fieldset(controls; disabled = map(!, session, session.on_open), style = "border:0;margin:0;padding:0;min-width:0"))
end

Base.show(io::IO, ::ManipulateApp) = print(io, "Cropbox interactive output")
Base.showable(::MIME"text/html", ::ManipulateApp) = true
bonitoapp(f) = Bonito.App(f; title = "Cropbox")
Base.show(io::IO, ::MIME"text/html", widget::ManipulateApp) = begin
    notebookframe(io, bonitoapp(s -> manipulatedom(s, widget.setup(s)..., true)))
    nothing
end
notebookframe(io, app, connection = notebookconnection()) = begin
    # Bonito shares DOM ids and a JS connection across outputs; isolate notebook kernels.
    session = Bonito.Session(connection; asset_server = Bonito.NoServer(), title = app.title)
    session.io_context[] = Bonito.get_io_context(io)
    MANIPULATE_SESSIONS[session] = nothing
    html = sprint(x -> Bonito.page_html(x, session, app))
    Bonito.mark_displayed!(session)
    onload = """
        const body = this.contentDocument.body;
        const resize = () => { this.style.height = Math.ceil(body.getBoundingClientRect().height) + 'px'; };
        new this.contentWindow.ResizeObserver(resize).observe(body);
        resize();
        """
    show(io, MIME"text/html"(), DOM.iframe(;
        srcdoc = html, title = "Cropbox interactive output", style = "border:0;width:100%;height:100px", onload))
    session
end

manipulatedom(session, inputs, output, notebook) = begin
    L = []
    previous = Symbol(0)
    for (s, k, u, w) in inputs
        s != previous && s != Symbol(0) && push!(L, DOM.div(string(s); style = "color:#6b5787;margin-top:0.5em"))
        previous = s
        n = if w isa Bonito.Slider
            labels = [repr(v; context = :compact => true) for v in w.values[]]
            width = max(3, maximum(length, labels))
            readout = DOM.output(labels[w.index[]]; style = "width:$(width)ch;flex-shrink:0;text-align:right;color:#47839c")
            Bonito.onjs(session, w.index, js"index => $(readout).textContent = $(labels)[index - 1]")
            w.attributes[:oninput] = js"event => $(readout).textContent = $(labels)[event.target.valueAsNumber - 1]"
            DOM.div(w, readout; style = "display:flex;align-items:center;gap:0.75em;min-width:0")
        else
            w
        end
        push!(L, DOM.label(DOM.span(label(k, u)), n))
    end
    controls = DOM.div(L...; style = MANIPULATE_STYLE)
    notebook && !isempty(inputs) && (controls = notebookcontrols(session, controls))
    dom = DOM.div(controls, output)
    # Iframes do not inherit the notebook's page styles.
    notebook && pushfirst!(Bonito.children(dom), DOM.style("body {margin:0;font:14px system-ui;color:#333;} img {max-width:100%;height:auto;}"))
    dom
end

manipulatewidget(session, V, v, u) = begin
    V isa Type && V <: Enum && (V = collect(instances(V)))
    if V isa Bool
        w = Bonito.Checkbox(ismissing(v) ? V : v)
    elseif V isa AbstractArray{<:Union{Real,Quantity}} && !(eltype(V) <: Bool)
        V, v = deunitfy(V, u), deunitfy(v, u)
        isempty(V) && throw(ArgumentError("interactive parameter values must not be empty"))
        value = ismissing(v) ? V[(1 + length(V)) ÷ 2] : v
        w = Bonito.Slider(V; value)
        w.attributes[:onchange] = js"event => $(w.index).notify(event.target.valueAsNumber)"
    elseif V isa Union{AbstractArray,AbstractDict}
        options = collect(V)
        isempty(options) && throw(ArgumentError("interactive parameter values must not be empty"))
        f = V isa AbstractDict ? last : identity
        index = ismissing(v) ? 1 : findfirst(x -> isequal(f(x), v), options)
        isnothing(index) && throw(ArgumentError("initial value $v is not among the interactive parameter values"))
        option_to_string = V isa AbstractDict ? p -> string(first(p)) : string
        w = Bonito.Dropdown(options; index, option_to_string, style = nothing)
        return w, map(f, session, w.value)
    else
        throw(ArgumentError("unsupported values for interaction: $V"))
    end
    w, w.value
end

"""
    manipulate(f::Function; parameters, config=())

Create an interactive output updated by callback `f`. In JupyterLab a widget
manager can use the running Julia kernel directly. The Bonito HTML alternative
uses `jupyter-server-proxy` in the Jupyter server environment.

# Arguments
- `f::Function`: callback returning a plot or another displayable value; interactively updated configuration `c` is provided.
- `parameters`: parameters adjustable with interactive widgets; value should be an iterable.
- `config=()`: a baseline configuration.
"""
manipulate(f::Function; parameters, config = ()) = begin
    P = configure(parameters)
    C = configure(config)
    K = parameterkeys(P)
    U = parameterunits(P)
    notebook = isdefined(Main, :IJulia) && Main.IJulia.inited
    setup = function (session)
        O = Bonito.Observable[]
        inputs = []
        for (s, Q) in P, (k, V) in Q
            u = fieldunit(s, k)
            w, o = manipulatewidget(session, V, option(C, s, k), u)
            push!(O, o)
            push!(inputs, (s, k, u, w))
        end
        output = if isempty(O)
            f(C)
        else
            map(session, O...) do V...
                X = parameterzip(K, V, U)
                f(configure(C, X, codify(X, :__manipulate__)))
            end
        end
        inputs, output
    end
    notebook ? ManipulateApp(setup) : bonitoapp(s -> manipulatedom(s, setup(s)..., false))
end

"""
    manipulate(args...; parameters, kwargs...)

Create an interactive plot by calling `manipulate` with `visualize` as a callback.

See also: [`visualize`](@ref)

# Arguments
- `args`: positional arguments for `visualize`.
- `parameters`: parameters for `manipulate`.
- `kwargs`: keyword arguments for `visualize`.
"""
manipulate(args...; parameters, config = (), kwargs...) = manipulate(function (c)
    visualize(args...; config = c, kwargs...)
end; parameters, config)

"""
    Cropbox.reset_manipulate()

Reset notebook widget connections if controls stop responding after a refresh.
Then re-run the `manipulate(...)` output cells; their selections return to the
initial configuration. This resets Cropbox widget sessions in the current
Julia kernel, while preserving other Julia variables and server settings.

Use only for recovery, not during normal initialization or inside `manipulate`.
"""
reset_manipulate() = begin
    foreach(close, collect(keys(MANIPULATE_SESSIONS)))
    empty!(MANIPULATE_SESSIONS)
    Bonito.Page()
end

export manipulate
