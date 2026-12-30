using Test

"""
    test_evaluate_approxeq(actual, expected; rtol=1e-12, atol=1e-14, broken=false)

Test that two results returned by `evaluate` contain the same arrays, with every
array approximately equal. Set `broken=true` for an expected test failure.
"""
function test_evaluate_approxeq(actual, expected; rtol=1e-12, atol=1e-14, broken=false)
    matches = keys(actual) == keys(expected) &&
              all(name -> isapprox(actual[name], expected[name]; rtol, atol), keys(actual))
    @test matches broken=broken
end
