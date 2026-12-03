module LanHEP

using SHA, Scratch, Pkg.Artifacts, LazyArtifacts
using TermInterface

include("CalcHEP.jl")
using .CalcHEP
export CalcHEP, CalcHEPModel, CalcHEPParticle, CalcHEPVariable, CalcHEPConstraint,
       CalcHEPVertex, read_calchep_model

export lanhep_rootpath, run_lanhep, LExpr, LSym, LNum, LCall,
       LParameter, LParticle, LLet, LTerm, LModel,
       parse_lanhep_expr, to_lanhep, to_mdl, lhp,
       lparameter, lscalar, lspinor, lvector, llet, lterm, push_statement!,
       @lsymbols, @lfunctions, @lex_str, @lanhep_str

const SCAFFOLD = 1 

const ARTIFACTS_TOML = joinpath(dirname(@__DIR__), "Artifacts.toml")

const _SOURCE = Ref{String}("")

const _CACHE = Dict{String, String}()
const _LOCK = ReentrantLock()

_resolve(name, builder) = lock(() -> get!(builder, _CACHE, name), _LOCK)

function _gen_lanhep()
    hash = artifact_hash("lanhep", ARTIFACTS_TOML)
    hash === nothing && error("artifact \"lanhep\" not bound in $ARTIFACTS_TOML")
    artifact_exists(hash) || ensure_artifact_installed("lanhep", ARTIFACTS_TOML)
    return artifact_path(hash)
end

lanhep_rootpath() = _resolve("lanhep", _gen_lanhep)

source!(path::AbstractString) = (_SOURCE[] = abspath(path))

function _srcroot()
    isempty(_SOURCE[]) || return _SOURCE[]
    @isdefined(lanhep_rootpath) &&
        return abspath(Base.invokelatest(lanhep_rootpath))
    isdefined(Main, :lanhep_rootpath) &&
        return abspath(Base.invokelatest(Main.lanhep_rootpath))
    error("LanHEP: source location unknown — call LanHEP.source!(path), " *
          "or define lanhep_rootpath() inside this module or in Main.")
end

function _srcdir()
    root = _srcroot()
    isfile(joinpath(root, "Makefile")) && return root
    for d in sort!(readdir(root; join = true))
        isdir(d) && isfile(joinpath(d, "Makefile")) && return d
    end
    error("LanHEP: no Makefile found under $root")
end

_tail(file, n) = isfile(file) ? join(last(readlines(file), n), '\n') : "<no log>"

function _run_logged(cmd::Cmd, dir, tag)
    log = joinpath(mkpath(joinpath(dir, ".jl_logs")), tag * ".log")
    @info "LanHEP: running `$(join(cmd.exec, ' '))`" dir log
    ok = open(io -> success(pipeline(Cmd(cmd; dir = String(dir));
                                     stdout = io, stderr = io)), log, "w")
    ok || error("LanHEP: step '$tag' failed in $dir.\nFull log: $log — " *
                "last lines:\n" * _tail(log, 40))
    return log
end

function _make()
    for m in ("gmake", "make")
        p = Sys.which(m)
        p === nothing || return p
    end
    error("LanHEP: GNU make not found on PATH")
end

function _tree_hash(dir::AbstractString)
    ctx = SHA.SHA256_CTX()
    for (root, dirs, files) in walkdir(dir)
        filter!(d -> !startswith(d, "."), dirs)
        for f in sort!(files)
            startswith(f, ".") && continue
            SHA.update!(ctx, codeunits(relpath(joinpath(root, f), dir)))
            SHA.update!(ctx, read(joinpath(root, f)))
        end
    end
    return bytes2hex(SHA.digest!(ctx))
end

function build!()::String
    src   = _srcdir()
    bld   = @get_scratch!("lanhep-" * first(_tree_hash(src), 12))
    stamp = joinpath(bld, ".jl_built")
    bin   = joinpath(bld, "lhep")
    isfile(stamp) && read(stamp, String) == "v$SCAFFOLD" && isfile(bin) && return bin

    @info "LanHEP: one-time build…"
    make = _make()
    cp(src, bld; force = true)
    chmod(bld, 0o755; recursive = true)
    _run_logged(`$make`, bld, "build")
    isfile(bin) || error("LanHEP: build finished but produced no `lhep` at " *
                         "$bin — see $(joinpath(bld, ".jl_logs"))")
    write(stamp, "v$SCAFFOLD")
    return bin
end

##

abstract type LExpr end
 
struct LSym <: LExpr
    name::Symbol
end
 
struct LNum <: LExpr
    value::Number
end
 
_toL(x::LExpr)         = x
_toL(x::Integer)       = LNum(x)
_toL(x::Rational)      = LNum(x)
_toL(x::AbstractFloat) = LNum(x)
_toL(x::Symbol)        = LSym(x)
 
struct LCall <: LExpr
    op::Any
    args::Vector{LExpr}
    LCall(op, args) = new(op, LExpr[_toL(a) for a in args])
end

for op in (:+, :-, :*, :/, :^)
    @eval Base.$op(a::LExpr, b::LExpr) = LCall($op, LExpr[a, b])
    @eval Base.$op(a::LExpr, b::Number) = LCall($op, LExpr[a, _toL(b)])
    @eval Base.$op(a::Number, b::LExpr) = LCall($op, LExpr[_toL(a), b])
end
Base.:-(a::LExpr) = LCall(-, LExpr[a])
Base.:+(a::LExpr) = a
Base.literal_pow(::typeof(^), a::LExpr, ::Val{p}) where {p} = LCall(^, LExpr[a, _toL(p)])
 
_indexsym(i::LSym) = i
_indexsym(i::Symbol) = LSym(i)
_indexsym(i::AbstractString) = LSym(Symbol(i))
Base.getindex(x::LExpr, idxs...) = LCall(:index, LExpr[x, (_indexsym(i) for i in idxs)...])
 
struct LFun
    name::Symbol
end
(f::LFun)(args...) = LCall(f.name, collect(args))

Base.sqrt(x::LExpr) = LCall(:sqrt, LExpr[x])

Base.show(io::IO, x::LExpr) = print(io, to_lanhep(x))
 
Base.:(==)(a::LSym,  b::LSym)  = a.name  == b.name
Base.:(==)(a::LNum,  b::LNum)  = a.value == b.value
Base.:(==)(a::LCall, b::LCall) = a.op == b.op && a.args == b.args
Base.:(==)(a::LExpr, b::LExpr) = false
 
Base.hash(x::LSym,  h::UInt) = hash(x.name,  hash(:LSym, h))
Base.hash(x::LNum,  h::UInt) = hash(x.value, hash(:LNum, h))
Base.hash(x::LCall, h::UInt) = hash(x.args,  hash(x.op, hash(:LCall, h)))

TermInterface.isexpr(::LCall) = true
TermInterface.isexpr(::LSym)  = false
TermInterface.isexpr(::LNum)  = false
TermInterface.iscall(::LCall) = true
TermInterface.iscall(::LSym)  = false
TermInterface.iscall(::LNum)  = false
TermInterface.head(x::LCall)      = x.op
TermInterface.children(x::LCall)  = x.args
TermInterface.operation(x::LCall) = x.op
TermInterface.arguments(x::LCall) = x.args
TermInterface.metadata(::LExpr)   = nothing
TermInterface.maketerm(::Type{<:LExpr}, op, args, metadata) = LCall(op, args)
TermInterface.maketerm(::Type{<:LExpr}, op, args)           = LCall(op, args)

to_lanhep(x) = _lser(x)
 
_lser(x::LSym)          = _lname(x.name)
_lser(x::LNum)          = _lser_num(x.value)
_lser(x::LCall)         = _lser_call(x.op, x.args)
_lser(x::Number)        = _lser_num(x)
_lser(x::Symbol)        = _lname(x)
_lser(x::AbstractString) = String(x)
function _lser(x)
    if iscall(x)
        return _lser_call(operation(x), collect(arguments(x)))
    elseif isexpr(x)
        error("to_lanhep: cannot serialize non-call expression: $(x)")
    else
        return string(x)
    end
end
 
_lser_num(x::Integer) = string(x)
function _lser_num(x::Rational)
    d = denominator(x)
    d == 1 ? string(numerator(x)) : string(numerator(x), "/", d)
end
_lser_num(x::AbstractFloat) = string(x)
_lser_num(x::Number) = string(x)

_isbareident(s::AbstractString) =
    !isempty(s) && (isletter(first(s)) || first(s) == '_') &&
    all(c -> isletter(c) || isdigit(c) || c == '_', s)
_lname(name) = (s = string(name); _isbareident(s) ? s : "'" * s * "'")
 
function _lprec(op)
    if op === (+) || op === (-)
        return 1
    elseif op === (*) || op === (/)
        return 2
    elseif op === (^)
        return 3          # power (**)
    elseif op === :index
        return 5          # index binds tightest
    else
        return 4          # named function call / atom
    end
end
 
function _lwrap(x, threshold::Int)
    s = to_lanhep(x)
    if iscall(x) && _lprec(operation(x)) <= threshold
        return "(" * s * ")"
    end
    return s
end
 
_lopname(op::Symbol) = string(op)
function _lopname(op)
    try
        return string(nameof(op))
    catch
        return string(op)
    end
end

function _lser_add(args)
    io = IOBuffer()
    for (k, a) in enumerate(args)
        s = _lwrap(a, 0)
        if k == 1
            print(io, s)
        elseif startswith(s, "-")
            print(io, s)
        else
            print(io, "+", s)
        end
    end
    return String(take!(io))
end
 
function _lser_call(op, args)
    args = collect(args)
    if op === :index
        base = args[1]
        idxs = @view args[2:end]
        return _lwrap(base, 4) * join("^" .* (to_lanhep(i) for i in idxs))
    elseif op === (+)
        return _lser_add(args)
    elseif op === (-)
        n = length(args)
        if n == 1
            return "-" * _lwrap(args[1], 2)
        elseif n == 2
            l = _lwrap(args[1], 0)
            r = _lwrap(args[2], 1)
            startswith(r, "-") && (r = "(" * r * ")")
            return l * "-" * r
        else
            error("to_lanhep: `-` with $n arguments is unsupported")
        end
    elseif op === (*)
        return join((_lwrap(a, 1) for a in args), "*")
    elseif op === (/)
        length(args) == 2 || error("to_lanhep: `/` expects 2 arguments")
        return _lwrap(args[1], 1) * "/" * _lwrap(args[2], 2)
    elseif op === (^)
        length(args) == 2 || error("to_lanhep: `**` expects 2 arguments")
        return _lwrap(args[1], 3) * "**" * _lwrap(args[2], 3)
    else
        return _lopname(op) * "(" * join((to_lanhep(a) for a in args), ",") * ")"
    end
end

mutable struct _LParser
    c::Vector{Char}
    i::Int
end
_lpeek(p::_LParser)  = p.i     <= length(p.c) ? p.c[p.i]     : '\0'
_lpeek2(p::_LParser) = p.i + 1 <= length(p.c) ? p.c[p.i + 1] : '\0'
_leof(p::_LParser) = p.i > length(p.c)
function _lskipws!(p::_LParser)
    while p.i <= length(p.c) && isspace(p.c[p.i])
        p.i += 1
    end
end
_lisidentstart(c::Char) = isletter(c) || c == '_'
_lisidentchar(c::Char)  = isletter(c) || isdigit(c) || c == '_'

function parse_lanhep_expr(str::AbstractString)
    p = _LParser(collect(str), 1)
    _lskipws!(p)
    _leof(p) && error("parse_lanhep_expr: empty input")
    e = _lparse_add(p)
    _lskipws!(p)
    _leof(p) || error("parse_lanhep_expr: unexpected trailing input at position " *
                      string(p.i) * ": " * String(p.c[p.i:end]))
    return e
end
 
function _lparse_add(p::_LParser)
    left = _lparse_mul(p)
    while true
        _lskipws!(p)
        c = _lpeek(p)
        if c == '+'
            p.i += 1; left = LCall(+, LExpr[left, _lparse_mul(p)])
        elseif c == '-'
            p.i += 1; left = LCall(-, LExpr[left, _lparse_mul(p)])
        else
            return left
        end
    end
end
 
function _lparse_mul(p::_LParser)
    left = _lparse_unary(p)
    while true
        _lskipws!(p)
        c = _lpeek(p)
        if c == '*' && _lpeek2(p) != '*'          # single * (** is handled deeper)
            p.i += 1; left = LCall(*, LExpr[left, _lparse_unary(p)])
        elseif c == '/'
            p.i += 1; left = LCall(/, LExpr[left, _lparse_unary(p)])
        else
            return left
        end
    end
end
 
function _lparse_unary(p::_LParser)
    _lskipws!(p)
    c = _lpeek(p)
    if c == '-'
        p.i += 1; return LCall(-, LExpr[_lparse_unary(p)])
    elseif c == '+'
        p.i += 1; return _lparse_unary(p)
    else
        return _lparse_power(p)
    end
end
 
function _lparse_power(p::_LParser)
    base = _lparse_postfix(p)
    _lskipws!(p)
    if _lpeek(p) == '*' && _lpeek2(p) == '*'      # ** (power)
        p.i += 2
        return LCall(^, LExpr[base, _lparse_unary(p)])
    end
    return base
end
 
function _lparse_postfix(p::_LParser)
    base = _lparse_atom(p)
    idxs = LExpr[]
    while true
        _lskipws!(p)
        if _lpeek(p) == '^'
            p.i += 1
            _lskipws!(p)
            _lisidentstart(_lpeek(p)) ||
                error("parse_lanhep_expr: expected an index name after '^' at position " * string(p.i))
            push!(idxs, _lparse_symbol_or_call(p))
        else
            break
        end
    end
    return isempty(idxs) ? base : LCall(:index, LExpr[base, idxs...])
end
 
function _lparse_atom(p::_LParser)
    _lskipws!(p)
    c = _lpeek(p)
    if c == '('
        p.i += 1
        e = _lparse_add(p)
        _lskipws!(p)
        _lpeek(p) == ')' || error("parse_lanhep_expr: expected ')' at position " * string(p.i))
        p.i += 1
        return e
    elseif c == '\''
        return _lparse_quoted(p)
    elseif isdigit(c)
        return _lparse_number(p)
    elseif _lisidentstart(c)
        return _lparse_symbol_or_call(p)
    else
        error("parse_lanhep_expr: unexpected character '" * string(c) *
              "' at position " * string(p.i))
    end
end
 
function _lparse_number(p::_LParser)
    start = p.i
    while p.i <= length(p.c) && isdigit(p.c[p.i]); p.i += 1; end
    isfloat = false
    if _lpeek(p) == '.'
        isfloat = true; p.i += 1
        while p.i <= length(p.c) && isdigit(p.c[p.i]); p.i += 1; end
    end
    if _lpeek(p) == 'e' || _lpeek(p) == 'E'
        isfloat = true; p.i += 1
        (_lpeek(p) == '+' || _lpeek(p) == '-') && (p.i += 1)
        while p.i <= length(p.c) && isdigit(p.c[p.i]); p.i += 1; end
    end
    s = String(p.c[start:p.i-1])
    return isfloat ? LNum(parse(Float64, s)) : LNum(parse(BigInt, s))
end
 
function _lparse_quoted(p::_LParser)
    p.i += 1                    # opening '
    start = p.i
    while p.i <= length(p.c) && p.c[p.i] != '\''; p.i += 1; end
    p.i <= length(p.c) || error("parse_lanhep_expr: unterminated quoted name")
    name = Symbol(String(p.c[start:p.i-1]))
    p.i += 1                    # closing '
    return LSym(name)
end
 
function _lparse_symbol_or_call(p::_LParser)
    start = p.i
    while p.i <= length(p.c) && _lisidentchar(p.c[p.i]); p.i += 1; end
    name = Symbol(String(p.c[start:p.i-1]))
    _lskipws!(p)
    if _lpeek(p) == '('
        p.i += 1
        args = LExpr[]
        _lskipws!(p)
        if _lpeek(p) != ')'
            push!(args, _lparse_add(p)); _lskipws!(p)
            while _lpeek(p) == ','
                p.i += 1; push!(args, _lparse_add(p)); _lskipws!(p)
            end
        end
        _lpeek(p) == ')' || error("parse_lanhep_expr: expected ')' in argument list at position " * string(p.i))
        p.i += 1
        return LCall(name, args)
    else
        return LSym(name)
    end
end

macro lsymbols(names::Symbol...)
    assigns = [:($(esc(n)) = LSym($(QuoteNode(n)))) for n in names]
    return Expr(:block, assigns..., :(($(map(esc, names)...),)))
end

macro lfunctions(names::Symbol...)
    assigns = [:($(esc(n)) = LFun($(QuoteNode(n)))) for n in names]
    return Expr(:block, assigns..., :(($(map(esc, names)...),)))
end

macro lex_str(s)
    return :(parse_lanhep_expr($s))
end

"""
    lanhep"…"

Raw-string macro for LanHEP model text: no `\$`-interpolation and no escape
processing, so Lagrangians paste verbatim.
"""
macro lanhep_str(s)
    return s
end

struct LParameter
    name::Symbol
    value::LExpr
    description::String
end
LParameter(name, value; description::AbstractString="") =
    LParameter(Symbol(name), _toL(value), String(description))

struct LParticle
    kind::Symbol
    name::String
    antiname::String
    fullname::String
    options::Vector{String}
end

struct LLet
    name::Symbol
    indices::Vector{Symbol}
    value::LExpr
end
LLet(name, value; indices=Symbol[]) =
    LLet(Symbol(name), collect(Symbol, indices), _toL(value))

struct LTerm
    expr::LExpr
end
LTerm(expr::Union{Number,Symbol}) = LTerm(_toL(expr))

_pname(x) = string(x)
_pname(::Nothing) = ""
_valstr(v) = v isa LExpr ? to_lanhep(v) : string(v)
_massopt(kw, m::Symbol)         = kw * " " * string(m)
_massopt(kw, m::AbstractString) = kw * " " * m
_massopt(kw, m::Tuple)          = kw * " " * string(m[1]) * " = " * _valstr(m[2])
 
function _particle(kind, name;
                   antiname=nothing, fullname=string(name),
                   color=nothing, gauge::Bool=false,
                   mass=nothing, width=nothing, pdg=nothing,
                   options=String[])
    opts = String[]
    color === nothing || push!(opts, "color " * string(color))
    gauge && push!(opts, "gauge")
    mass  === nothing || push!(opts, _massopt("mass", mass))
    width === nothing || push!(opts, _massopt("width", width))
    pdg   === nothing || push!(opts, "pdg " * string(pdg))
    append!(opts, options)
    return LParticle(Symbol(kind), _pname(name), _pname(antiname), string(fullname), opts)
end

lscalar(name; kwargs...) = _particle(:scalar, name; kwargs...)
lspinor(name; kwargs...) = _particle(:spinor, name; kwargs...)
lvector(name; kwargs...) = _particle(:vector, name; kwargs...)

lparameter(name, value; kwargs...) = LParameter(name, value; kwargs...)
llet(name, value; kwargs...)       = LLet(name, value; kwargs...)
lterm(expr)                        = LTerm(expr)

_mdl(s::AbstractString) = String(s)               # raw passthrough
 
_mdl(p::LParameter) = "parameter " * string(p.name) * " = " * to_lanhep(p.value) *
                      (isempty(p.description) ? "" : ": '" * p.description * "'")
 
function _mdl(pt::LParticle)
    spec = isempty(pt.antiname) ? _lname(pt.name) :
           _lname(pt.name) * "/" * _lname(pt.antiname)
    fn   = _lname(pt.fullname)
    body = isempty(pt.options) ? fn : "(" * join([fn; pt.options], ", ") * ")"
    return string(pt.kind) * " " * spec * ": " * body
end
 
function _mdl(l::LLet)
    lhs = string(l.name) * join("^" .* string.(l.indices))
    return "let " * lhs * " = " * to_lanhep(l.value)
end
 
_mdl(t::LTerm) = "lterm " * to_lanhep(t.expr)

struct LModel
    name::String
    number::Int
    statements::Vector{Any}
end
LModel(name, number::Integer) = LModel(string(name), Int(number), Any[])

push_statement!(m::LModel, s) = (push!(m.statements, s); m)

function to_mdl(m::LModel)
    io = IOBuffer()
    println(io, "model ", _lname(m.name), "/", m.number, ".")
    for s in m.statements
        line = _mdl(s)
        endswith(rstrip(line), ".") || (line = line * ".")   # add terminator unless present
        println(io, line)
    end
    return String(take!(io))
end

_lanhep_format_flags(f::Symbol) =
    f === :calchep    ? ["-ca"]     :
    f === :comphep    ? ["-co"]     :
    f === :feynarts   ? ["-fa"]     :
    f === :ufo        ? ["-ufo"]    :
    f === :latex      ? ["-tex"]    :
    f === :micromegas ? ["-mOmega"] :
    f === :default    ? String[]    :
    error("run_lanhep: unknown format :$f " *
          "(use :calchep, :ufo, :feynarts, :comphep, :latex, :micromegas, or :default)")

_safename(name) = (s = replace(string(name), r"[^A-Za-z0-9_]" => "_");
                   isempty(s) ? "model" : s)

function run_lanhep(model::LModel; format::Symbol=:calchep,
                    dir::AbstractString=mktempdir(),
                    extra::AbstractVector{<:AbstractString}=String[])
    return _run_lanhep(to_mdl(model), _safename(model.name), format, dir, extra)
end

function run_lanhep(mdl::AbstractString; name="model", format::Symbol=:calchep,
                    dir::AbstractString=mktempdir(),
                    extra::AbstractVector{<:AbstractString}=String[])
    return _run_lanhep(String(mdl), _safename(name), format, dir, extra)
end

function _run_lanhep(mdl_text::AbstractString, name::AbstractString,
                     format::Symbol, dir::AbstractString, extra)
    mkpath(dir)
    mdlfile = joinpath(dir, name * ".mdl")
    write(mdlfile, mdl_text)
    lhep  = build!()                                   # cached after the first call
    flags = _lanhep_format_flags(format)
    cmd   = `$lhep $flags $extra $(abspath(mdlfile))`  # absolute path → opened verbatim
    _run_logged(cmd, dir, "lhep")                      # cwd=dir, so output + lhep.log land here
    return String(dir)
end

function lhp(model::LModel; dir::AbstractString=mktempdir(),
                       extra::AbstractVector{<:AbstractString}=String[])
    out = run_lanhep(model; format=:calchep, dir=dir, extra=extra)
    return read_calchep_model(out; number=model.number)
end

end # module LanHEP
