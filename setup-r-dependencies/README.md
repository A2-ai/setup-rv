# setup-r-dependencies

Install the R packages your workflow needs with [rv](https://github.com/a2-ai/rv).
It works like [`r-lib/actions/setup-r-dependencies`](https://github.com/r-lib/actions/tree/v2/setup-r-dependencies), so you can usually swap one for the other without changing anything else.

You don't need an `rproject.toml`.
The action reads your DESCRIPTION file and the packages you list, writes an rv project in the runner's temp directory, and runs `rv sync`.
It doesn't use pak.

## Usage

```yaml
steps:
  - uses: actions/checkout@v4
  - uses: r-lib/actions/setup-r@v2
    with:
      use-public-rspm: true
  - uses: JosiahParry/setup-rv/setup-r-dependencies@main
    with:
      extra-packages: any::rcmdcheck
      needs: check
  - uses: r-lib/actions/check-r-package@v2
```

If rv isn't on the `PATH`, the action installs the latest release for you.

## Inputs

| Input | Default | Description |
|-------|---------|-------------|
| `packages` | `deps::., any::sessioninfo` | Which packages to install, separated by commas or new lines. |
| `extra-packages` | | Any extra packages to install on top of `packages`. |
| `needs` | | Which `Config/Needs/*` fields to install from each `deps::` package's DESCRIPTION, such as `check` or `website`. |
| `working-directory` | `.` | The directory that paths such as `deps::.` are relative to. |
| `dependencies` | `"all"` | Which dependencies of `deps::` packages to install. `"all"` or `TRUE` also installs Suggests. `NA` or `"hard"` installs only Depends, Imports and LinkingTo. |
| `bioconductor` | `auto` | Whether to add the Bioconductor repositories. `auto` adds them when you use `bioc::` or a DESCRIPTION has a `biocViews` field. |
| `install-sysdeps` | `true` | Install missing system dependencies on Linux with the system package manager. |
| `rv-version` | | Which version of rv to install. Leave blank to use the rv already on the `PATH`, or the latest release if there is none. |
| `cache` | `true` | Whether to cache the package library between runs. Use `always` to save the cache even when the job fails. |
| `cache-version` | `1` | Change this to start over with a fresh cache. |
| `install-pandoc` | | Whether to install pandoc. By default it's installed when it isn't on the `PATH` and a `deps::` package depends on rmarkdown. |
| `pandoc-version` | `3.8.3` | Which version of pandoc to install. |
| `install-quarto` | `auto` | Whether to install quarto. `auto` installs it when there's a `.qmd` file in `working-directory`. |
| `quarto-version` | `release` | Which version of quarto to install. |

The action also prepends the library to `R_LIBS_USER` for later steps, and returns its path in the `library` output.

## Package specs

| Spec | What it installs |
|------|------------------|
| `pkg`, `any::pkg`, `cran::pkg` | `pkg` from the repositories. |
| `bioc::pkg` | `pkg` from Bioconductor. |
| `deps::path` | The dependencies of the package at `path`, but not the package itself. |
| `local::path` | The package at `path`. |
| `owner/repo`, `github::owner/repo` | A package from GitHub. Add `@ref` for a tag, branch or commit, `/subdir` for a package in a subdirectory, or `#123` for a pull request. |
| `gitlab::owner/repo`, `bitbucket::owner/repo` | A package from GitLab or Bitbucket. |
| `git::https://host/repo.git@ref` | A package from any git repository. |
| `url::https://host/pkg_1.0.0.tar.gz` | A package archive from a URL. |

When the action can't tell a package's name from the spec, write it in front, as in `mypkg=git::https://host/repo.git`.
`Remotes` in your DESCRIPTION file work too, because rv reads them itself.

## Differences from r-lib's action

- **Repositories** come from `getOption("repos")`, the same as `rv init`, so whatever `setup-r` sets up is used.
- **Versions** can't be pinned with `pkg@1.2.3`, because rv installs whichever version the repositories provide. Point the repositories at a snapshot instead.
- **There's no `upgrade` input.** There's no lockfile, so rv always installs the newest versions the repositories have.
- **There's no `pak-version` or `lockfile-create-lib` input**, since the action doesn't use pak.
- **`@*release` refs** aren't supported. Use a tag or a branch.
