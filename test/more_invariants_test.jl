@testitem "Invariants hold for real objects" begin
    using Test
    using TypeContracts
    using BaseTypeContracts
    using Logging: AbstractLogger, ConsoleLogger, SimpleLogger, NullLogger
    import Base: AbstractLock, AbstractPattern

    @testset "AbstractString" begin
        @test test_behavior(String, AbstractString, ["", "abc", "héllo", String(UInt8[0xff, 0x41])]).passed
        @test test_behavior(SubString{String}, AbstractString, [SubString("héllo", 2), SubString("abc", 2, 1)]).passed
    end

    @testset "IO" begin
        closed = IOBuffer()
        close(closed)
        @test test_behavior(IOBuffer, IO, [IOBuffer("abc"), IOBuffer(; read = true, write = true), closed]).passed
        @test test_behavior(typeof(devnull), IO, [devnull]).passed
        path, stream = mktemp()
        r = test_behavior(IOStream, IO, [stream])
        @test r.passed
        @test all(x -> x.passed, r.results)
        # The copy shares the file handle, so a law that closed it would close `stream`.
        @test isopen(stream)
        close(stream)
        @test isempty(read(path))
    end

    @testset "AbstractChannel" begin
        full = Channel{Int}(2)
        put!(full, 7)
        closed = Channel{Int}(1)
        close(closed)
        r = test_behavior(Channel{Int}, AbstractChannel, [Channel{Int}(1), Channel{Int}(0), full, closed])
        @test r.passed
        @test all(x -> x.passed, r.results)
        @test isready(full)
    end

    @testset "AbstractLock" begin
        held = ReentrantLock()
        lock(held)
        r = test_behavior(ReentrantLock, AbstractLock, [ReentrantLock(), held])
        @test all(x -> x.passed, r.results)
        @test !isempty(r.results)
        @test islocked(held)
        unlock(held)
        @test all(x -> x.passed, test_behavior(Threads.SpinLock, AbstractLock, [Threads.SpinLock()]).results)
    end

    @testset "AbstractPattern" begin
        @test test_behavior(Regex, AbstractPattern, [r"a", r"", r"é", r"^$"]).passed
    end

    @testset "AbstractDisplay" begin
        @test test_behavior(TextDisplay, AbstractDisplay, [TextDisplay(IOBuffer()), TextDisplay(devnull)]).passed
    end

    @testset "AbstractLogger" begin
        @test test_behavior(ConsoleLogger, AbstractLogger, [ConsoleLogger(IOBuffer())]).passed
        @test test_behavior(SimpleLogger, AbstractLogger, [SimpleLogger(IOBuffer())]).passed
        @test test_behavior(NullLogger, AbstractLogger, [NullLogger()]).passed
    end

    @testset "Ref" begin
        @test test_behavior(Base.RefValue{Int}, Ref, [Ref(1)]).passed
        @test test_behavior(Base.RefValue{Any}, Ref, [Ref{Any}("s")]).passed
        @test test_behavior(Base.RefArray{Int, Vector{Int}, Nothing}, Ref, [Ref([1, 2], 2)]).passed
    end

    @testset "AbstractMatch" begin
        ms = [match(r"(a)(?<n>b)", "ab"), match(r"x", "xyz"), match(r"(a)?b", "b")]
        @test test_behavior(RegexMatch, AbstractMatch, ms).passed
    end
end

@testitem "Invariants reject broken implementations" begin
    using Test
    using TypeContracts
    using BaseTypeContracts
    using Logging: AbstractLogger, LogLevel
    import Base: AbstractLock, AbstractPattern
    import Logging

    @eval module Broken
    using Logging: Logging, AbstractLogger
    import Base: AbstractLock, AbstractPattern

    struct LyingLength <: AbstractString end
    Base.ncodeunits(::LyingLength) = 1
    Base.codeunit(::LyingLength) = UInt8
    Base.codeunit(::LyingLength, ::Int) = 0x61
    Base.isvalid(::LyingLength, i::Int) = i == 1
    Base.iterate(::LyingLength, i::Int = 1) = i == 1 ? ('a', 2) : nothing
    Base.length(::LyingLength) = 99

    struct NonBoolIO <: IO end
    Base.isopen(::NonBoolIO) = 1

    struct NonBoolChannel <: AbstractChannel{Int} end
    Base.isopen(::NonBoolChannel) = 1

    mutable struct NeverHeld <: AbstractLock end
    Base.trylock(::NeverHeld) = true
    Base.islocked(::NeverHeld) = false
    Base.unlock(::NeverHeld) = nothing

    struct Disagreeing <: AbstractPattern end
    Base.occursin(::Disagreeing, ::AbstractString) = true
    Base.findnext(::Disagreeing, ::AbstractString, ::Int) = nothing

    struct OutOfBounds <: AbstractPattern end
    Base.occursin(::OutOfBounds, ::AbstractString) = true
    Base.findnext(::OutOfBounds, s::AbstractString, ::Int) = 1:(ncodeunits(s) + 5)

    struct ThrowingDisplay <: AbstractDisplay end
    Base.displayable(::ThrowingDisplay, ::MIME"text/plain") = true
    Base.display(::ThrowingDisplay, x) = error("cannot display")

    struct WrongLevels <: AbstractLogger end
    Logging.min_enabled_level(::WrongLevels) = 1
    Logging.shouldlog(::WrongLevels, args...) = 1

    struct WrongEltype <: Ref{Int} end
    Base.getindex(::WrongEltype) = "not an Int"

    struct MissingKey <: AbstractMatch end
    Base.keys(::MissingKey) = [1, 2]
    Base.length(::MissingKey) = 1
    Base.getindex(::MissingKey, i::Int) = i == 1 ? "a" : throw(BoundsError())
    end

    failures(T, K, o) = [x.description for x in test_behavior(T, K, [o]).results if !x.passed]

    @test "length equals the number of characters" in failures(Broken.LyingLength, AbstractString, Broken.LyingLength())
    @test "isopen returns a Bool" in failures(Broken.NonBoolIO, IO, Broken.NonBoolIO())
    @test "isopen returns a Bool" in failures(Broken.NonBoolChannel, AbstractChannel, Broken.NonBoolChannel())
    @test "a successful trylock holds the lock until unlock" in failures(Broken.NeverHeld, AbstractLock, Broken.NeverHeld())
    @test "occursin agrees with findnext" in failures(Broken.Disagreeing, AbstractPattern, Broken.Disagreeing())
    @test "a match lies within the string" in failures(Broken.OutOfBounds, AbstractPattern, Broken.OutOfBounds())
    @test "a display accepting text/plain can display a value" in failures(Broken.ThrowingDisplay, AbstractDisplay, Broken.ThrowingDisplay())
    @test "min_enabled_level returns a LogLevel" in failures(Broken.WrongLevels, AbstractLogger, Broken.WrongLevels())
    @test "shouldlog returns a Bool" in failures(Broken.WrongLevels, AbstractLogger, Broken.WrongLevels())
    @test "dereferencing gives a value of the element type" in failures(Broken.WrongEltype, Ref, Broken.WrongEltype())
    @test "every key can be indexed" in failures(Broken.MissingKey, AbstractMatch, Broken.MissingKey())
end

@testitem "Ref and AbstractMatch contracts" begin
    using Test
    using TypeContracts
    using BaseTypeContracts
    using BaseTypeContracts: check, base_contract_types

    @test Ref in base_contract_types()
    @test AbstractMatch in base_contract_types()

    @testset "Ref methods are optional: Ptr and CFunction have no getindex" begin
        for T in (Base.RefValue{Int}, Ptr{Int}, Base.CFunction)
            @test satisfies(T, Ref).satisfied
            @test check(T)[Ref].satisfied
        end
        @test !isempty(satisfies(Ptr{Int}, Ref).missing_optional)
        @test isempty(satisfies(Base.RefValue{Int}, Ref).missing_optional)
    end

    @testset "AbstractMatch" begin
        @test satisfies(RegexMatch, AbstractMatch).satisfied
        @eval struct EmptyMatch <: AbstractMatch end
        @test !satisfies(EmptyMatch, AbstractMatch).satisfied
    end
end

@testitem "Fallbacks satisfy the numeric contracts; invariants catch them" begin
    using Test
    using TypeContracts
    using BaseTypeContracts

    # Documented in the guide: `hasmethod` finds Base's promotion fallbacks, so only
    # `test_behavior` can tell that these types implement nothing.
    @eval module EmptyNumeric
    struct N <: Number end
    struct R <: Real end
    struct I <: Integer end
    end
    for (T, K) in ((EmptyNumeric.N, Number), (EmptyNumeric.R, Real), (EmptyNumeric.I, Integer))
        @test implements(T, K)
        @test !test_behavior(T, K, [T()]).passed
    end
end
