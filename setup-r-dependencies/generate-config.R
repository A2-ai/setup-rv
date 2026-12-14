# Requires: R >= v4.2

# use rlang rather than rely on 4.4+
`%||%` <- rlang::`%||%`

# ensure GHA recognizes the error
fail <- function(...) {
  cat("::error::", ..., "\n", sep = "")
  quit(save = "no", status = 1)
}

# print output to github to store
write_output <- function(key, value) {
  cat(
    key,
    "=",
    value,
    "\n",
    file = Sys.getenv("GITHUB_OUTPUT"),
    sep = "",
    append = TRUE
  )
}

split_specs <- function(x) {
  unique(grep(".", strsplit(x, "[[:space:],]+")[[1]], value = TRUE))
}

# util to read DESCRIPTION file with GHA errors
read_description <- function(path) {
  file <- file.path(path, "DESCRIPTION")
  if (!file.exists(file)) {
    fail("Couldn't find a DESCRIPTION file in ", path, ".")
  }
  read.dcf(file)[1, ]
}
pkg_re <- "^[A-Za-z][A-Za-z0-9.]*$"

parse_spec <- function(spec) {
  name <- NA_character_
  if (grepl("^[A-Za-z][A-Za-z0-9.]*=", spec)) {
    name <- sub("=.*$", "", spec)
    spec <- sub("^[^=]*=", "", spec)
  }
  type <- if (grepl("^[a-z]+::", spec)) {
    sub("::.*$", "", spec)
  } else if (grepl("^(https?|ftp)://", spec)) {
    "url"
  } else if (grepl("^(\\.|/|~|[A-Za-z]:[/\\\\])", spec)) {
    "local"
  } else if (grepl("/", spec, fixed = TRUE)) {
    "github"
  } else {
    "standard"
  }
  body <- sub("^[a-z]+::", "", spec)
  if (type %in% c("deps", "local")) {
    body <- normalizePath(
      path.expand(if (nzchar(body)) body else "."),
      winslash = "/",
      mustWork = FALSE
    )
  } else if (is.na(name) && type == "url") {
    name <- sub("_.*$", "", basename(sub("[?#].*$", "", body)))
  } else if (is.na(name) && grepl("/", body, fixed = TRUE)) {
    location <- sub("#.*$", "", body)
    name <- if (grepl(":", location, fixed = TRUE)) {
      sub("\\.git$", "", sub("@.*$", "", basename(location)))
    } else {
      strsplit(sub("@.*$", "", location), "/")[[1]][2]
    }
  }
  list(name = name, type = type, body = body)
}

project_dir <- normalizePath(
  Sys.getenv("RV_PROJECT_DIR"),
  winslash = "/",
  mustWork = FALSE
)
unlink(project_dir, recursive = TRUE)
dir.create(project_dir, recursive = TRUE, showWarnings = FALSE)

dependencies <- eval(parse(text = Sys.getenv("INPUT_DEPENDENCIES")))
if (is.list(dependencies)) {
  dependencies <- dependencies$direct
}
install_suggestions <- isTRUE(dependencies) ||
  (is.character(dependencies) && any(c("all", "Suggests") %in% dependencies))
bioconductor <- Sys.getenv("INPUT_BIOCONDUCTOR")
if (!bioconductor %in% c("auto", "true", "false")) {
  fail("`bioconductor` must be auto, true or false, not `", bioconductor, "`.")
}

needs <- split_specs(Sys.getenv("INPUT_NEEDS"))
specs <- split_specs(paste(
  Sys.getenv("INPUT_PACKAGES"),
  Sys.getenv("INPUT_EXTRA_PACKAGES")
))

for (spec in grep("^deps::", specs, value = TRUE)) {
  desc <- read_description(parse_spec(spec)$body)
  desc_remotes <- split_specs(desc["Remotes"])
  names(desc_remotes) <- vapply(
    desc_remotes,
    function(r) parse_spec(r)$name,
    ""
  )
  for (need in needs) {
    needed <- strsplit(desc[paste0("Config/Needs/", need)], ",")[[1]]
    needed <- trimws(sub("\\(.*$", "", needed[!is.na(needed)]))
    needed <- needed[nzchar(needed)]
    specs <- unique(c(
      specs,
      ifelse(needed %in% names(desc_remotes), desc_remotes[needed], needed)
    ))
  }
}

n <- length(specs)
entries <- vector(mode = "list", n)
github <- character(n)
remotes <- character(n)
hashed_files <- character(n)

# flags that track is bioconductor or pandoc are needed
use_bioc <- FALSE
needs_pandoc <- FALSE

for (i in seq_along(specs)) {
  spec <- specs[[i]]
  p <- parse_spec(spec)
  name <- p$name
  type <- p$type
  body <- p$body

  if (type %in% c("standard", "any", "cran")) {
    if (grepl("@", body, fixed = TRUE)) {
      fail(
        "rv installs whichever version the repositories provide, so it can't install `",
        spec,
        "`. Remove the version, or point the repositories at a snapshot that has it."
      )
    }
    entries[[i]] <- body
  } else if (type == "bioc") {
    use_bioc <- TRUE
    entries[[i]] <- list(name = body, bioconductor = TRUE)
  } else if (type == "local") {
    desc <- read_description(body)
    hashed_files[i] <- file.path(body, "DESCRIPTION")
    entries[[i]] <- list(name = desc[["Package"]], path = body)
  } else if (type == "deps") {
    desc <- read_description(body)

    hashed_files[i] <- file.path(body, "DESCRIPTION")

    entry <- list(
      name = desc[["Package"]],
      path = body,
      dependencies_only = TRUE
    )

    if (install_suggestions) {
      entry$install_suggestions <- TRUE
    }

    entries[[i]] <- entry

    if (!is.na(desc["biocViews"])) {
      use_bioc <- TRUE
    }

    direct <- desc[c("Depends", "Imports", "LinkingTo", "Suggests")]

    if (any(grepl("\\brmarkdown\\b", direct, perl = TRUE))) {
      needs_pandoc <- TRUE
    }
  } else if (type == "url") {
    if (!grepl(pkg_re, name)) {
      fail(
        "Couldn't work out the package name for `",
        spec,
        "`. Write it as `name=url::",
        body,
        "`."
      )
    }

    entries[[i]] <- list(name = name, url = body)
  } else if (type == "github" && !grepl("#", body, fixed = TRUE)) {
    if (grepl("@\\*", body)) {
      fail(
        "rv can't install `",
        spec,
        "` because it doesn't support `@*release`. Use a tag or a branch instead."
      )
    }
    parts <- strsplit(sub("@.*$", "", body), "/")[[1]]

    if (length(parts) < 2) {
      fail(
        "`",
        spec,
        "` isn't a valid GitHub package. Write it as `owner/repo`."
      )
    }

    ref <- if (grepl("@", body, fixed = TRUE)) {
      paste0("@", sub("^[^@]*@", "", body))
    } else {
      ""
    }

    subdir <- if (length(parts) > 2) {
      paste0(":", paste(parts[-(1:2)], collapse = "/"))
    } else {
      ""
    }
    github[i] <- paste0(parts[1], "/", parts[2], ref, subdir)
  } else {
    if (is.na(name) || !grepl(pkg_re, name)) {
      fail(
        "Couldn't work out the package name for `",
        spec,
        "`. Write it as `name=",
        type,
        "::",
        body,
        "`."
      )
    }
    remotes[i] <- paste0(name, "=", type, "::", body)
  }
}

entries <- Filter(Negate(is.null), entries)
github <- github[nzchar(github)]
remotes <- remotes[nzchar(remotes)]
hashed_files <- hashed_files[nzchar(hashed_files)]

if (length(remotes) > 0) {
  remotes_dir <- file.path(project_dir, "remotes")
  dir.create(remotes_dir, showWarnings = FALSE)
  writeLines(
    c(
      "Package: setupRdependencies",
      "Version: 0.0.0",
      paste0("Imports: ", paste(sub("=.*$", "", remotes), collapse = ", ")),
      paste0("Remotes: ", paste(remotes, collapse = ", "))
    ),
    file.path(remotes_dir, "DESCRIPTION")
  )
  entries <- c(
    list(list(
      name = "setupRdependencies",
      path = remotes_dir,
      dependencies_only = TRUE
    )),
    entries
  )
}

repos <- getOption("repos")
repos <- repos[!is.na(repos) & nzchar(repos)]
repos[repos == "@CRAN@"] <- "https://cloud.r-project.org"
aliases <- names(repos) %||% rep("", length(repos))
aliases <- make.unique(
  ifelse(nzchar(aliases), aliases, paste0("repo", seq_along(repos))),
  sep = "_"
)
urls <- sub("/__linux__/[^/]+", "", unname(repos))
repositories <- unname(Map(
  function(alias, url) list(alias = alias, url = url),
  aliases,
  urls
))
use_bioc <- bioconductor == "true" || (bioconductor == "auto" && use_bioc)
if (use_bioc && !any(grepl("bioconductor.org", urls, fixed = TRUE))) {
  repositories <- c(repositories, list(list(bioconductor = "auto")))
}

project <- Filter(
  Negate(is.null),
  list(
    name = "setup-r-dependencies",
    r_version = paste(
      R.version$major,
      sub("\\..*$", "", R.version$minor),
      sep = "."
    ),
    use_devel = if (nzchar(R.version$status)) TRUE,
    repositories = repositories,
    dependencies = entries
  )
)
config_file <- file.path(project_dir, "rproject.toml")
tomledit::write_toml(
  tomledit::toml(use_lockfile = FALSE, project = project),
  config_file
)
github_file <- file.path(project_dir, "github-packages.txt")
writeLines(github, github_file)

hash_file <- file.path(project_dir, "hashes.txt")
writeLines(tools::md5sum(c(config_file, github_file, hashed_files)), hash_file)
write_output("hash", tools::md5sum(hash_file))
write_output("needs-pandoc", tolower(needs_pandoc))
write_output("os-version", sessionInfo()$running)
write_output("r-arch", R.version$arch)
write_output("r-version", paste(R.version.string, R.version[["svn rev"]]))
