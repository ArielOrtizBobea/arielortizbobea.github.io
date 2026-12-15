#!/usr/bin/env Rscript
# ============================================================================
#  build_cv.R — Generate the CV PDF from _data/*.yml
#
#  Usage:    Rscript cv/build_cv.R
#  Output:   cv/output/ortiz-bobea-cv.pdf
#
#  Pipeline:
#    1. Read every _data/*.yml the CV uses.
#    2. Build each section as a character vector of LaTeX lines.
#    3. Write cv/cv-body.tex (auto-generated; gitignored).
#    4. Compile cv/cv.tex with pdflatex (via tinytex).
#    5. Move the resulting PDF to cv/output/.
#
#  Base R + yaml only. No tidyverse, no external CSL/biblatex.
# ============================================================================

suppressPackageStartupMessages({
  library(yaml)
})

# ----- Paths -----
script_args <- commandArgs(trailingOnly = FALSE)
fa <- grep("--file=", script_args, fixed = TRUE, value = TRUE)
if (length(fa) > 0) {
  script_path <- normalizePath(sub("--file=", "", fa[1]))
} else if (!is.null(attr(sys.frames()[[1L]], "ofile"))) {
  script_path <- normalizePath(attr(sys.frames()[[1L]], "ofile"))
} else {
  script_path <- normalizePath(file.path(getwd(), "cv", "build_cv.R"))
}
cv_dir     <- dirname(script_path)
repo_root  <- dirname(cv_dir)
data_dir   <- file.path(repo_root, "_data")
output_dir <- file.path(cv_dir, "output")
body_tex   <- file.path(cv_dir, "cv-body.tex")

dir.create(output_dir, showWarnings = FALSE, recursive = TRUE)

# ----- Read data -----
read_d <- function(n) yaml::read_yaml(file.path(data_dir, paste0(n, ".yml")))

profile    <- read_d("profile")
education  <- read_d("education")
employment <- read_d("employment")
papers     <- read_d("papers")
talks      <- read_d("talks")
grants     <- read_d("grants")
awards     <- read_d("awards")
service    <- read_d("service")
students   <- read_d("students")
referee    <- read_d("referee")
teaching   <- read_d("teaching")
topics     <- read_d("topics")
team       <- read_d("team")

# ============================================================================
#  Helpers
# ============================================================================

`%||%` <- function(a, b) if (is.null(a) || length(a) == 0) b else a

tex_escape <- function(x) {
  if (is.null(x)) return("")
  x <- as.character(x)
  x <- gsub("\\", "\\textbackslash{}", x, fixed = TRUE)
  x <- gsub("&", "\\&",  x, fixed = TRUE)
  x <- gsub("%", "\\%",  x, fixed = TRUE)
  x <- gsub("$", "\\$",  x, fixed = TRUE)
  x <- gsub("#", "\\#",  x, fixed = TRUE)
  x <- gsub("_", "\\_",  x, fixed = TRUE)
  x <- gsub("{", "\\{",  x, fixed = TRUE)
  x <- gsub("}", "\\}",  x, fixed = TRUE)
  x <- gsub("~", "\\textasciitilde{}", x, fixed = TRUE)
  x <- gsub("^", "\\textasciicircum{}", x, fixed = TRUE)
  # Straight quotes print as closing quotes on both sides in LaTeX. Turn a
  # balanced "..." into ``...'' and an opening ' (after a space or bracket)
  # into `, leaving apostrophes inside or at the end of words alone.
  x <- gsub('"([^"]*)"', "``\\1''", x, perl = TRUE)
  x <- gsub("(^|[\\s(\\[])'", "\\1`", x, perl = TRUE)
  x
}

# Build name+alias set from team.yml so we can bold AOB in author lists
aob_entry <- Filter(function(m) identical(m$name, "Ariel Ortiz-Bobea"), team)[[1]]
aob_names <- tolower(c(aob_entry$name, aob_entry$aliases))
is_aob <- function(s) tolower(s) %in% aob_names

render_author <- function(name) {
  esc <- tex_escape(name)
  if (is_aob(name)) paste0("\\textbf{", esc, "}") else esc
}

# Map a free-form link label (e.g. "press release", "code + data") to a
# normalized short tag for pill rendering. Returns NA for labels we
# choose not to show on the CV (e.g. podcast, coverage).
normalize_link_label <- function(label) {
  if (is.null(label)) return(NA_character_)
  s <- tolower(label)
  if (grepl("code",        s)) return("code")
  if (grepl("preprint",    s)) return("preprint")
  if (grepl("press",       s)) return("press")
  if (grepl("award",       s)) return("award")
  if (grepl("polic",       s)) return("policy")
  NA_character_  # skip everything else (coverage, podcast, op-ed, etc.)
}

# Render pills for a paper's `links` array (skips unsupported categories).
render_link_pills <- function(links) {
  if (is.null(links) || length(links) == 0) return("")
  parts <- character(0)
  for (l in links) {
    tag <- normalize_link_label(l$label)
    if (is.na(tag)) next
    parts <- c(parts, paste0("\\cvpill{", l$url, "}{", tag, "}"))
  }
  if (length(parts) == 0) return("")
  paste0(" ", paste(parts, collapse = "\\,"))
}

render_authors <- function(authors, threshold = 10) {
  if (length(authors) == 0) return("")
  if (length(authors) <= threshold) {
    parts <- vapply(authors, render_author, character(1))
    n <- length(parts)
    if (n == 1) return(parts)
    if (n == 2) return(paste(parts, collapse = " and "))
    return(paste(paste(parts[-n], collapse = ", "), parts[n], sep = ", and "))
  }
  # > threshold authors: truncate to "First, ..., AOB, et al."
  # AOB stays visible so the credit is preserved on mega-author papers.
  aob_idx <- which(vapply(authors, is_aob, logical(1)))
  first <- render_author(authors[[1]])
  if (length(aob_idx) == 0) {
    paste0(first, ", et al.")
  } else if (aob_idx[1] == 1) {
    paste0(first, ", et al.")
  } else {
    paste0(first, ", \\ldots, ", render_author(authors[[aob_idx[1]]]), ", et al.")
  }
}

# Month/year range "MM/YYYY--MM/YYYY" or "MM/YYYY--present".
# With break_range = TRUE (default), ranges break across two lines via
# \newline so the date column in tabularx stays narrow. With FALSE,
# ranges render as a single line (used when there is no narrow column,
# e.g. when the range sits at the end of an itemize entry).
format_range_my <- function(item, break_range = TRUE) {
  start <- if (!is.null(item$month_start)) {
    sprintf("%d/%d", item$month_start, item$year_start)
  } else {
    as.character(item$year_start)
  }
  sep <- if (break_range) "--\\newline " else "--"
  if (isTRUE(item$current)) return(paste0(start, sep, "present"))
  if (!is.null(item$year_end)) {
    end <- if (!is.null(item$month_end)) {
      sprintf("%d/%d", item$month_end, item$year_end)
    } else {
      as.character(item$year_end)
    }
    if (start == end) start else paste0(start, sep, end)
  } else {
    start
  }
}

format_range_y <- function(item, break_range = TRUE) {
  sep <- if (break_range) "--\\newline " else "--"
  if (isTRUE(item$current)) return(paste0(item$year_start, sep, "present"))
  if (!is.null(item$year_end) && item$year_end != item$year_start) {
    paste0(item$year_start, sep, item$year_end)
  } else {
    as.character(item$year_start)
  }
}

# Date helpers for talks
as_date_safe <- function(x) {
  if (inherits(x, "Date")) return(x)
  if (is.null(x)) return(NA)
  as.Date(as.character(x))
}

# Day-of-month as a plain integer (portable; avoids %-d which is not
# supported on all strftime implementations including R on macOS).
day_of <- function(d) as.integer(format(d, "%d"))

format_talk_date <- function(date, date_end = NULL, approx = FALSE) {
  d <- as_date_safe(date)
  if (is.na(d)) return("")
  if (isTRUE(approx)) return(format(d, "%B %Y"))
  if (is.null(date_end)) {
    return(paste0(format(d, "%B "), day_of(d), ", ", format(d, "%Y")))
  }
  de <- as_date_safe(date_end)
  if (format(d, "%Y-%m") == format(de, "%Y-%m")) {
    paste0(format(d, "%B "), day_of(d), "--", day_of(de), ", ", format(d, "%Y"))
  } else if (format(d, "%Y") == format(de, "%Y")) {
    paste0(format(d, "%B "), day_of(d), "--", format(de, "%B "), day_of(de), ", ", format(d, "%Y"))
  } else {
    paste0(format(d, "%B "), day_of(d), ", ", format(d, "%Y"),
           "--", format(de, "%B "), day_of(de), ", ", format(de, "%Y"))
  }
}

# Papers that belong in the "Publications" section: only those already out
# online (status "Published"). Everything else -- including accepted papers
# not yet online -- is work in progress.
is_publication <- function(p) {
  identical(p$status, "Published")
}

# Book chapters carry `type: chapter` in papers.yml and get their own section.
# pages/research.md splits its lists on the same field.
is_chapter <- function(p) {
  identical(p$type, "chapter")
}

# Stage order for "Work in progress": least advanced at the top, accepted at
# the bottom. Ties keep file order; statuses not listed here sort first.
# Keep in sync with `stages` in pages/research.md.
stage_order <- c(
  "In preparation", "Under review",
  "Revisions requested (R1)", "Resubmitted (R1)",
  "Revisions requested (R2)", "Resubmitted (R2)",
  "Revisions requested (R3)", "Resubmitted (R3)",
  "Accepted"
)
stage_rank <- function(p) {
  r <- match(p$status, stage_order)
  if (is.na(r)) 0L else r
}

# Map papers.yml status values to the CV labels AOB prefers
# ("Revisions requested" → "R&R", "Under review" → "Submitted").
status_label <- function(s) {
  switch(s,
    "Revisions requested (R1)" = "R\\&R (R1)",
    "Revisions requested (R2)" = "R\\&R (R2)",
    "Revisions requested (R3)" = "R\\&R (R3)",
    "Under review"             = "Submitted",
    s
  )
}

format_thousands <- function(n) {
  formatC(n, big.mark = ",", format = "d")
}

format_amount <- function(item) {
  if (is.null(item$amount_total)) return("")
  s <- paste0("\\$", format_thousands(item$amount_total))
  if (isTRUE(item$amount_approx)) s <- paste("approx.", s)
  if (!is.null(item$amount_managed)) {
    s <- paste0(s, " (AOB-managed: \\$", format_thousands(item$amount_managed), ")")
  }
  s
}

cv_section <- function(title) {
  c("", paste0("\\cvsection{", tex_escape(title), "}"), "")
}

cv_subsection <- function(title) {
  paste0("\\cvsubsection{", tex_escape(title), "}")
}

# Render a single "date-prefix" entry as a paragraph with hanging indent,
# so the year/range sits at the left margin and the description wraps to
# align with where the description starts. Paragraph-flow lets LaTeX
# break between entries — unlike a tabularx which is atomic per page.
date_entry <- function(date, body, date_width = "0.85in") {
  paste0(
    "\\noindent\\hangindent=", date_width, "\\hangafter=1",
    "\\makebox[", date_width, "][l]{", date, "}",
    body,
    "\\par"
  )
}

# ============================================================================
#  Section builders
# ============================================================================

# Country name → ISO 3166-1 alpha-3 code (for the compact citizenship line).
# Extend as needed; falls back to the original name if not listed.
country_code <- function(name) {
  codes <- list(
    "Dominican Republic" = "DOM",
    "Italy"              = "ITA",
    "United States"      = "USA",
    "France"             = "FRA",
    "Spain"              = "ESP",
    "Germany"            = "DEU",
    "United Kingdom"     = "GBR"
  )
  codes[[name]] %||% name
}

# ----- Header: name, then address on the left and contact on the right -----
# The date is in the footer only.
build_header <- function() {
  addr <- paste(vapply(profile$address, tex_escape, character(1)), collapse = "\\\\\n")
  cit  <- paste(vapply(profile$citizenship, function(c) tex_escape(country_code(c)), character(1)),
                collapse = ", ")
  website_display <- sub("^https?://", "", profile$website)
  today <- paste0(format(Sys.Date(), "%B "), format(Sys.Date(), "%Y"))
  # "Ariel Ortiz-Bobea" -> "AOB"; the footer carries initials and date on
  # every page, as the Dyson promotion dossier requires.
  initials <- paste(substr(strsplit(profile$name, "[ -]+")[[1]], 1, 1), collapse = "")
  c(
    paste0("\\gdef\\cvinitials{", tex_escape(initials), "}\\gdef\\cvdate{", tex_escape(today), "}%"),
    paste0("\\noindent{\\LARGE\\bfseries\\textls[40]{\\MakeUppercase{", tex_escape(profile$name), "}}}\\par"),
    "\\vspace{0.8em}",
    "\\noindent",
    "\\begin{minipage}[t]{0.7\\textwidth}\\raggedright",
    addr,
    "\\end{minipage}\\hfill",
    "\\begin{minipage}[t]{0.28\\textwidth}\\raggedright",
    paste0("\\href{", profile$website, "}{", tex_escape(website_display), "}\\\\"),
    paste0("\\href{mailto:", profile$email, "}{", tex_escape(profile$email), "}\\\\"),
    if (!is.null(profile$googlescholar))
      paste0("\\href{https://scholar.google.com/citations?user=", profile$googlescholar,
             "}{Google Scholar}\\\\"),
    paste0(tex_escape(profile$phone), " (office)\\\\"),
    paste0("Citizenship: ", cit),
    "\\end{minipage}",
    "\\par"
  )
}

# ----- Education -----
build_education <- function() {
  out <- character(0)
  for (e in education) {
    main <- tex_escape(e$degree)
    if (!is.null(e$degree_equivalent)) main <- paste0(main, " (", tex_escape(e$degree_equivalent), ")")
    if (!is.null(e$field))           main <- paste0(main, ", ", tex_escape(e$field))
    main <- paste0(main, ", ", tex_escape(e$institution))
    if (!is.null(e$department))      main <- paste0(main, ", ", tex_escape(e$department))
    if (!is.null(e$institution_now)) main <- paste0(main, " (now ", tex_escape(e$institution_now), ")")
    out <- c(out, date_entry(as.character(e$year_end), main, date_width = "0.45in"))
  }
  out
}

# ----- Fields (research fields + Cornell graduate fields) -----
build_topics <- function() {
  line <- function(label, items) paste0(
    "\\noindent\\hangindent=1em\\hangafter=1\\textit{", label, ":} ",
    paste(vapply(items, tex_escape, character(1)), collapse = "; "), "\\par"
  )
  c(
    line("Research", topics$research_fields),
    line("Cornell graduate fields", topics$cornell_graduate_fields)
  )
}

# ----- Appointments and affiliations -----
# Cornell roles sit under a Cornell subheading and the rest under "Other
# appointments", so the reader sees where the Cornell group ends. The date
# column and years-only format match Editorial and Service. Current roles
# come first, then YAML order.
build_appointments <- function() {
  current_items <- Filter(function(x) isTRUE(x$current), employment)
  past_items    <- Filter(function(x) !isTRUE(x$current), employment)
  items <- c(current_items, past_items)
  is_cornell <- function(x) identical(x$institution, "Cornell University")
  role_entry <- function(a, show_institution) {
    body <- tex_escape(a$title)
    if (!is.null(a$department)) body <- paste0(body, ", ", tex_escape(a$department))
    if (show_institution) {
      if (!is.null(a$institution)) body <- paste0(body, ", ", tex_escape(a$institution))
      if (!is.null(a$location))    body <- paste0(body, ", ", tex_escape(a$location))
    }
    date_entry(format_range_y(a, break_range = FALSE), body, date_width = "1.05in")
  }
  c(
    cv_subsection("Cornell University, Ithaca, NY"),
    vapply(Filter(is_cornell, items), role_entry, character(1), show_institution = FALSE),
    cv_subsection("Other appointments"),
    vapply(Filter(Negate(is_cornell), items), role_entry, character(1), show_institution = TRUE)
  )
}

# ----- Working papers / Work in progress -----
build_working_papers <- function() {
  items <- Filter(function(p) !is_publication(p), papers)
  if (length(items) == 0) return(character(0))
  items <- items[order(vapply(items, stage_rank, integer(1)), seq_along(items))]
  # Same layout as Publications: "Authors, ``Title''. Status, Journal." with a
  # hanging indent, numbered from the top.
  out <- character(0)
  for (i in seq_along(items)) {
    p <- items[[i]]
    title <- if (!is.null(p$doi)) {
      paste0("\\href{", p$doi, "}{``", tex_escape(p$title), "''}")
    } else {
      paste0("``", tex_escape(p$title), "''")
    }
    auths <- render_authors(p$authors)
    status <- status_label(p$status)
    if (!is.null(p$journal)) status <- paste0(status, ", \\textit{", tex_escape(p$journal), "}")
    pills <- render_link_pills(p$links)
    out <- c(out, numbered_entry(i, paste0(auths, ", ", title, ". ", status, ".", pills)))
  }
  out
}

# One numbered entry with a hanging indent, so wrapped lines align after "N."
numbered_entry <- function(num, body) {
  paste0("\\noindent\\hangindent=2.2em\\hangafter=1",
         "\\makebox[2em][r]{", num, ".}\\hspace{0.2em}", body, "\\par")
}

# ----- Publications (published + accepted, newest at top, numbered oldest=1) -----
build_publications <- function() {
  pub <- Filter(function(p) is_publication(p) && !is_chapter(p), papers)
  if (length(pub) == 0) return(character(0))
  # Display newest first, but assign numbers so the oldest paper is 1.
  pub <- pub[order(vapply(pub, function(p) -as.integer(p$year %||% 0L), integer(1)))]
  total <- length(pub)
  out <- character(0)
  for (i in seq_along(pub)) {
    p <- pub[[i]]
    num <- total - i + 1L
    title <- if (!is.null(p$doi)) {
      paste0("\\href{", p$doi, "}{``", tex_escape(p$title), "''}")
    } else {
      paste0("``", tex_escape(p$title), "''")
    }
    auths <- render_authors(p$authors)
    cite <- paste0(" \\textit{", tex_escape(p$journal %||% ""), "} (", as.character(p$year), ")")
    if (!is.null(p$volume))     cite <- paste0(cite, " Vol.~", as.character(p$volume))
    if (!is.null(p$issue))      cite <- paste0(cite, ", No.~", as.character(p$issue))
    if (!is.null(p$pages))      cite <- paste0(cite, ", pp.~", tex_escape(as.character(p$pages)))
    if (!is.null(p$article_no)) cite <- paste0(cite, ", ", tex_escape(as.character(p$article_no)))
    pills <- render_link_pills(p$links)
    body <- paste0(auths, ", ", title, ".", cite, ".", pills)
    # Manual number prefix with hanging indent so wrapped lines align after "N."
    out <- c(out, paste0(
      "\\noindent\\hangindent=2.2em\\hangafter=1",
      "\\makebox[2em][r]{", num, ".}\\hspace{0.2em}", body, "\\par"
    ))
  }
  out
}

# ----- Book Chapters -----
build_book_chapters <- function() {
  ch <- Filter(function(p) is_publication(p) && is_chapter(p), papers)
  if (length(ch) == 0) return(character(0))
  ch <- ch[order(vapply(ch, function(p) -as.integer(p$year %||% 0L), integer(1)))]
  # Same layout and numbering as Publications (newest at top, oldest = 1).
  out <- character(0)
  for (i in seq_along(ch)) {
    p <- ch[[i]]
    title <- if (!is.null(p$doi)) {
      paste0("\\href{", p$doi, "}{``", tex_escape(p$title), "''}")
    } else {
      paste0("``", tex_escape(p$title), "''")
    }
    auths <- render_authors(p$authors)
    # `journal` holds the book's title for a chapter.
    out <- c(out, numbered_entry(length(ch) - i + 1L, paste0(
      auths, ", ", title, ". In \\textit{", tex_escape(p$journal), "} (",
      as.character(p$year), ").", render_link_pills(p$links)
    )))
  }
  out
}

# ----- Teaching (one row per course, terms+years aggregated) -----
# Collapse consecutive years to ranges within each term: e.g. "Fall 2014-2019"
# instead of "Fall 2014, Fall 2015, ..., Fall 2019".
collapse_years <- function(years) {
  years <- sort(unique(years))
  if (length(years) == 0) return("")
  groups <- list()
  current <- c(years[1])
  for (y in years[-1]) {
    if (y == tail(current, 1) + 1) current <- c(current, y)
    else { groups <- c(groups, list(current)); current <- y }
  }
  groups <- c(groups, list(current))
  parts <- vapply(groups, function(g) {
    if (length(g) == 1) as.character(g) else paste0(g[1], "--", tail(g, 1))
  }, character(1))
  paste(parts, collapse = ", ")
}

build_teaching <- function() {
  # Group offerings by course, then sort courses newest first
  courses <- list()
  course_order <- character(0)
  for (t in teaching) {
    # Key on number + title: a renumbered/renamed course (e.g. the two
    # incarnations of AEM 7010) gets its own row instead of being lumped
    # under the first title seen.
    key <- paste(t$course_number, t$course_title)
    if (is.null(courses[[key]])) {
      courses[[key]] <- list(
        course_number = t$course_number,
        course_title  = t$course_title,
        level         = t$level,
        offerings     = list()
      )
      course_order <- c(course_order, key)
    }
    courses[[key]]$offerings <- c(courses[[key]]$offerings, list(t))
  }
  # Sort by most recent offering (scheduled ones count); ties go to the course
  # first taught more recently.
  term_rank <- c(Winter = 1, Spring = 2, Summer = 3, Fall = 4)
  offering_times <- function(key) {
    vapply(courses[[key]]$offerings,
           function(o) o$year * 10 + term_rank[[o$term]], numeric(1))
  }
  latest <- vapply(course_order, function(k) max(offering_times(k)), numeric(1))
  first  <- vapply(course_order, function(k) min(offering_times(k)), numeric(1))
  course_order <- course_order[order(-latest, -first)]
  rows <- character(0)
  for (key in course_order) {
    co <- courses[[key]]
    # Within each course: group years by term
    # Scheduled (future) offerings are listed after the taught ones, each
    # marked "(scheduled)".
    taught <- Filter(function(o) !isTRUE(o$scheduled), co$offerings)
    sched  <- Filter(function(o) isTRUE(o$scheduled), co$offerings)
    by_term <- list()
    for (o in taught) {
      by_term[[o$term]] <- c(by_term[[o$term]] %||% integer(0), o$year)
    }
    term_strs <- vapply(names(by_term), function(tn) {
      paste0(tn, " ", collapse_years(by_term[[tn]]))
    }, character(1))
    sched_strs <- vapply(sched, function(o) paste0(o$term, " ", o$year, " (scheduled)"), character(1))
    offerings_text <- paste(c(term_strs, sched_strs), collapse = "; ")
    level_tag <- if (!is.null(co$level)) paste0(" \\textit{(", co$level, ")}") else ""
    rows <- c(rows, paste0(
      "\\noindent\\textbf{", tex_escape(co$course_number), "}, ",
      tex_escape(co$course_title), " --- ", offerings_text, level_tag, "\\par"
    ))
  }
  rows
}

# ----- Service (grouped by kind, year-range paragraph flow) -----
service_entry <- function(s, show_institution = TRUE) {
  line <- tex_escape(s$role)
  if (!is.null(s$journal))     line <- paste0(line, ", \\textit{", tex_escape(s$journal), "}")
  if (!is.null(s$group))       line <- paste0(line, ", ", tex_escape(s$group))
  if (show_institution && !is.null(s$institution)) line <- paste0(line, ", ", tex_escape(s$institution))
  if (!is.null(s$note))        line <- paste0(line, " (", tex_escape(s$note), ")")
  # 1.05in fits "2021--present"; the 0.85in default runs it into the role.
  date_entry(format_range_y(s, break_range = FALSE), line, date_width = "1.05in")
}

# Editorial roles are left out here; build_editorial() puts them in their
# own section on page 1, after Appointments, where peer CVs list them.
build_service <- function() {
  # Cornell is named in the subheadings, so its entries omit the institution.
  kinds <- list(
    department    = "Department, Cornell University",
    university    = "Cornell University",
    faculty_senate = "Faculty Senate, Cornell University",
    external      = "External"
  )
  out <- character(0)
  for (k in names(kinds)) {
    items <- Filter(function(s) identical(s$kind, k), service)
    if (length(items) == 0) next
    out <- c(out, cv_subsection(kinds[[k]]),
             vapply(items, service_entry, character(1),
                    show_institution = identical(k, "external")))
  }
  out
}

build_editorial <- function() {
  items <- Filter(function(s) identical(s$kind, "editorial"), service)
  vapply(items, service_entry, character(1))
}

# ----- Honors & Fellowships (year-prefix paragraph flow) -----
# Year column matches Education (0.45in). Year is printed on every row;
# repeated years are a sufficient grouping signal without bullets.
build_awards <- function() {
  if (length(awards) == 0) return(character(0))
  out <- character(0)
  for (a in awards) {
    desc <- tex_escape(a$title)
    if (!is.null(a$url))            desc <- paste0("\\href{", a$url, "}{", desc, "}")
    if (!is.null(a$granter))        desc <- paste0(desc, ", ", tex_escape(a$granter))
    if (!is.null(a$paper))          desc <- paste0(desc, " for ``", tex_escape(a$paper), "''")
    if (!is.null(a$collaborators))  desc <- paste0(desc, " (", tex_escape(a$collaborators), ")")
    if (!is.null(a$venue))          desc <- paste0(desc, ", ", tex_escape(a$venue))
    if (!is.null(a$note))           desc <- paste0(desc, " (", tex_escape(a$note), ")")
    out <- c(out, date_entry(as.character(a$year), desc, date_width = "0.45in"))
  }
  out
}

# ----- Grants (year-range-prefix paragraph flow, newest first) -----
build_grants <- function() {
  if (length(grants) == 0) return(character(0))
  # Sort newest first by start year (then end year as tiebreaker).
  ord <- order(
    -vapply(grants, function(g) as.integer(g$year_start %||% 0L), integer(1)),
    -vapply(grants, function(g) as.integer(g$year_end %||% g$year_start %||% 0L), integer(1))
  )
  grants <- grants[ord]
  out <- character(0)
  for (g in grants) {
    pieces <- c(tex_escape(g$funder))
    if (!is.null(g$program))        pieces <- c(pieces, tex_escape(g$program))
    if (!is.null(g$project_number)) pieces <- c(pieces, paste0("project ", tex_escape(g$project_number)))
    head <- paste(pieces, collapse = ", ")
    desc <- paste0(head, ". ``", tex_escape(g$title), ".''")
    if (!is.null(g$role))           desc <- paste0(desc, " Role: ", tex_escape(g$role), ".")
    if (!is.null(g$collaborators))  desc <- paste0(desc, " ", tex_escape(g$collaborators), ".")
    amt <- format_amount(g)
    if (nchar(amt) > 0)             desc <- paste0(desc, " Award: ", amt, ".")
    out <- c(out, date_entry(format_range_y(g, break_range = FALSE), desc))
  }
  out
}

# ----- Conferences & Seminars (one paragraph per year) -----
# Since the year is the heading, each entry only needs month-day on the
# left, matching the date-left convention used by other sections.
format_talk_date_short <- function(date, date_end = NULL, approx = FALSE) {
  d <- as_date_safe(date)
  if (is.na(d)) return("")
  if (isTRUE(approx)) return(format(d, "%B"))
  if (is.null(date_end)) return(paste0(format(d, "%b "), day_of(d)))
  de <- as_date_safe(date_end)
  if (format(d, "%Y-%m") == format(de, "%Y-%m")) {
    paste0(format(d, "%b "), day_of(d), "--", day_of(de))
  } else {
    paste0(format(d, "%b "), day_of(d), "--", format(de, "%b "), day_of(de))
  }
}

build_talks <- function() {
  # All AOB-presented talks, research + non-research combined. One paragraph
  # per year, year in the left margin (as in Honors), venues separated by
  # semicolons; "United States" is dropped from US locations. This keeps the
  # section near 1.5 pages instead of 3+ with one venue per line.
  # Keynotes are left out here; build_keynotes() lists them with titles.
  items <- Filter(function(t) is_aob(t$presenter) && is.null(t$keynote), talks)
  if (length(items) == 0) return(character(0))
  years <- vapply(items, function(t) {
    d <- as_date_safe(t$date)
    if (is.na(d)) NA_integer_ else as.integer(format(d, "%Y"))
  }, integer(1))
  ord <- order(-years, vapply(items, function(t) -as.numeric(as_date_safe(t$date)), numeric(1)))
  items <- items[ord]
  years <- years[ord]

  entry <- function(t) {
    venue <- tex_escape(t$venue)
    loc <- if (!is.null(t$location)) {
      paste0(", ", tex_escape(sub(",\\s*United States$", "", t$location)))
    } else ""
    role_note <- if (!is.null(t$role)) paste0(" [", tex_escape(t$role), "]") else ""
    paste0(venue, loc, role_note)
  }

  out <- character(0)
  for (y in unique(years)) {
    venues <- vapply(items[years == y], entry, character(1))
    # Several papers at one meeting would repeat the venue; list it once with a count.
    n_at <- table(venues)[unique(venues)]
    venues <- ifelse(n_at > 1, paste0(names(n_at), " (", n_at, " presentations)"), names(n_at))
    # A busy year runs over a dozen lines, so let this paragraph break across
    # pages; the preamble's \interlinepenalty=10000 would otherwise push it
    # whole to the next page and leave a gap.
    out <- c(out, paste0(
      "{\\interlinepenalty=0 ",
      date_entry(as.character(y), paste(venues, collapse = "; "), date_width = "0.45in"),
      "}"
    ))
  }
  out
}

# ----- Keynote talks (talks with a `keynote` field) -----
# One entry per talk with its title (if set yet), newest first, and a slides
# pill when the deck is published. Returns its own heading, or nothing when
# there are no keynotes, so the section never shows up empty.
build_keynotes <- function() {
  items <- Filter(function(t) is_aob(t$presenter) && !is.null(t$keynote), talks)
  if (length(items) == 0) return(character(0))
  items <- items[order(-vapply(items, function(t) as.numeric(as_date_safe(t$date)), numeric(1)))]
  site <- sub("/$", "", profile$website)
  entries <- vapply(items, function(t) {
    loc <- if (!is.null(t$location)) paste0(", ", tex_escape(sub(",\\s*United States$", "", t$location))) else ""
    title <- if (!is.null(t$title)) paste0("``", tex_escape(t$title), "''. ") else ""
    body <- paste0(title, tex_escape(t$keynote), ", ",
                   tex_escape(t$venue), loc, ".")
    if (!is.null(t$slides)) {
      url <- if (startsWith(t$slides, "/")) paste0(site, t$slides) else t$slides
      body <- paste0(body, " \\cvpill{", url, "}{slides}")
    }
    date_entry(format(as_date_safe(t$date), "%Y"), body, date_width = "0.45in")
  }, character(1))
  c(cv_section("Keynote Talks"), entries)
}

# ----- Students -----
build_students <- function() {
  # Render the year span: range if both start+end, single year if only end,
  # "YYYY-" if only start (ongoing postdoc), empty otherwise.
  year_span <- function(s) {
    if (!is.null(s$year_start) && !is.null(s$year_end)) {
      if (s$year_start == s$year_end) as.character(s$year_end)
      else paste0(s$year_start, "--", s$year_end)
    } else if (!is.null(s$year_end)) {
      as.character(s$year_end)
    } else if (!is.null(s$year_start)) {
      paste0(s$year_start, "--")
    } else {
      ""
    }
  }
  levels <- list(
    postdoc = "Postdocs",
    phd = "PhD Students (Applied Economics and Management unless noted)",
    ms = "MS Students (Applied Economics and Management)"
  )
  # The subheadings carry the program, so only other fields print by the name.
  default_fields <- c("Applied Economics", "Applied Economics and Management")
  # Legend goes at the top of the section
  out <- "{\\small ** indicates chair; * indicates co-chair.}"
  for (lv in names(levels)) {
    items <- Filter(function(s) identical(s$level, lv), students)
    if (length(items) == 0) next
    out <- c(out, cv_subsection(levels[[lv]]))
    out <- c(out, "\\begin{itemize}")
    for (s in items) {
      line <- tex_escape(s$name)
      if (!is.null(s$chair_role)) {
        marker <- switch(s$chair_role, chair = "**", co_chair = "*", "")
        if (nzchar(marker)) line <- paste0(line, "\\,", marker)
      }
      if (!is.null(s$field) && !(s$field %in% default_fields)) {
        line <- paste0(line, " (", tex_escape(s$field), ")")
      }
      span <- year_span(s)
      if (nchar(span) > 0) line <- paste0(line, ", ", span)
      if (!is.null(s$placement)) line <- paste0(line, " $\\rightarrow$ ", tex_escape(s$placement))
      if (!is.null(s$note))      line <- paste0(line, ". ", tex_escape(s$note))
      out <- c(out, paste0("\\item ", line))
    }
    out <- c(out, "\\end{itemize}")
  }
  out
}

# ----- Professional organizations (incl. refereeing) -----
build_prof_orgs <- function() {
  out <- character(0)
  # Memberships: current ones only, one line, no years (like the referee list)
  current <- Filter(function(m) isTRUE(m$current), referee$professional_organizations)
  out <- c(out, cv_subsection("Memberships"))
  out <- c(out, paste(vapply(current, function(m) tex_escape(m$name), character(1)),
                      collapse = "; "))
  # Referee
  out <- c(out, cv_subsection("Referee activities"))
  out <- c(out, paste0("\\textit{",
                       paste(vapply(referee$journals, tex_escape, character(1)),
                             collapse = "; "),
                       "}"))
  # Invited editor
  if (!is.null(referee$invited_editor) && length(referee$invited_editor) > 0) {
    out <- c(out, cv_subsection("Invited editor"))
    out <- c(out, paste(vapply(referee$invited_editor, tex_escape, character(1)),
                        collapse = "; "))
  }
  # Panels
  if (!is.null(referee$panels) && length(referee$panels) > 0) {
    # One run-in paragraph, like Memberships and the referee list above it.
    out <- c(out, cv_subsection("External reviews, grant and panel reviews"))
    panels <- vapply(referee$panels, function(p) {
      yrs <- if (!is.null(p$years)) paste(p$years, collapse = ", ") else as.character(p$year)
      paste0(tex_escape(p$funder), ", ", tex_escape(p$program), ", ", yrs)
    }, character(1))
    out <- c(out, paste(panels, collapse = "; "))
  }
  out
}

# ----- Languages -----
build_languages <- function() {
  parts <- vapply(profile$languages, function(l) {
    paste0(tex_escape(l$language), " (", tex_escape(l$level), ")")
  }, character(1))
  paste(parts, collapse = "; ")
}

# ============================================================================
#  Compose body
# ============================================================================

body <- c(
  build_header(),
  # ----- Identity / position -----
  cv_section("Appointments & Affiliations"),          build_appointments(),
  cv_section("Editorial Positions"),                  build_editorial(),
  cv_section("Education"),                            build_education(),
  cv_section("Fields"),                               build_topics(),
  # ----- Scholarly output -----
  cv_section("Publications"),                         build_publications(),
  cv_section("Work in progress"),                     build_working_papers(),
  cv_section("Book Chapters"),                        build_book_chapters(),
  cv_section("Honors & Fellowships"),                 build_awards(),
  cv_section("Grants"),                               build_grants(),
  build_keynotes(),                                   # adds its own heading
  cv_section("Conferences & Seminars"),               build_talks(),
  # ----- Teaching, advising, service (admin / institutional) -----
  cv_section("Teaching"),                             build_teaching(),
  cv_section("Graduate Students"),                    build_students(),
  cv_section("Service"),                              build_service(),
  cv_section("Professional Organizations"),           build_prof_orgs(),
  cv_section("Languages"),                            build_languages()
)

writeLines(body, body_tex)
cat("Wrote ", body_tex, " (", length(body), " lines)\n", sep = "")

# ============================================================================
#  Compile
# ============================================================================

old_wd <- getwd()
setwd(cv_dir)
on.exit(setwd(old_wd))

pdf_out <- tryCatch(
  tinytex::pdflatex("cv.tex", clean = TRUE),
  error = function(e) {
    cat("\nLaTeX compilation failed:\n", conditionMessage(e), "\n", sep = "")
    cat("Check cv/cv.log for details.\n")
    quit(status = 1)
  }
)

final_pdf <- file.path("output", "ortiz-bobea-cv.pdf")
file.copy("cv.pdf", final_pdf, overwrite = TRUE)

# Public location: the website's /assets/cv.pdf link picks this up.
assets_pdf <- file.path(repo_root, "assets", "cv.pdf")
file.copy("cv.pdf", assets_pdf, overwrite = TRUE)

# Yearly snapshot: written only on first build of each calendar year, so
# old CVs stay browsable at stable URLs (e.g. /assets/cv-archive/cv-2026.pdf).
archive_dir <- file.path(repo_root, "assets", "cv-archive")
dir.create(archive_dir, showWarnings = FALSE, recursive = TRUE)
year_snap <- file.path(archive_dir, paste0("cv-", format(Sys.Date(), "%Y"), ".pdf"))
if (!file.exists(year_snap)) {
  file.copy("cv.pdf", year_snap)
  cat("Wrote year snapshot: ", year_snap, "\n", sep = "")
}

file.remove("cv.pdf")
cat("Built ", file.path(cv_dir, final_pdf), "\n", sep = "")
cat("Updated ", assets_pdf, "\n", sep = "")
