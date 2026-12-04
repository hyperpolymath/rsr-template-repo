# SPDX-License-Identifier: MPL-2.0
using Documenter
using {{PROJECT_NAME}}

# A new package uses its module docstrings as the source of its API reference.
# A project with a hand-authored Documenter site supplies docs/src/index.md.
mktempdir() do generated
    source = joinpath(@__DIR__, "src")
    if !isdir(source)
        source = generated
        write(joinpath(source, "index.md"), """
        # {{PROJECT_NAME}}

        ```@autodocs
        Modules = [{{PROJECT_NAME}}]
        ```
        """)
    end
    makedocs(;
        root = @__DIR__,
        source = source,
        build = joinpath(@__DIR__, "build"),
        modules = [{{PROJECT_NAME}}],
        sitename = string(nameof({{PROJECT_NAME}})),
        doctest = true,
        remotes = nothing,
    )
end
