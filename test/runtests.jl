using Test
using Libxc

include("testutils.jl")

# Wrap in an outer testset to get a full report if one test fails
@testset "Libxc.jl" begin
    if "gpu" in ARGS
        include("gpu.jl")
    else
        include("properties.jl")
        include("cpu.jl")
        include("fd_consistency.jl")
        include("threshold_semantics.jl")
    end
end  # outer wrapper
