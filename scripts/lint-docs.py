#!/usr/bin/env python3
import argparse
import os
import re
import subprocess
import sys
from collections import Counter, defaultdict
from dataclasses import dataclass
from urllib.parse import unquote

# 이 날짜까지의 기록은 내용을 고치지 않으므로 문체 검사에서 뺀다. 링크는 계속 검사한다.
FROZEN_THROUGH = "2026-12-19"
FROZEN_RECORD = re.compile(r"^docs/incidents/(\d{4}-\d{2}-\d{2})-[^/]+\.md$")
PROCEDURE_DOC = re.compile(r"^(README\.md|docs/runbooks/[^/]+\.md|docs/templates/runbook\.md)$")

STYLE_RULES = {
    "emoji": re.compile(
        "[\U0001F000-\U0001FAFF\u2600-\u27BF\u2B1B\u2B1C\u2B50\u2B55\u3030\u303D]\uFE0F?"
    ),
    "dash": re.compile(r"[\u2013\u2014]|(?<=[^\s|]) -{1,2} (?=[^\s|])"),
    "arrow": re.compile(r"→|⇒|←|↔|->|<-"),
    "middle-dot": re.compile(r"(?<=\S)[·ㆍ・](?=\S)"),
    "slash": re.compile(r"(?<=[\w)]) ?/ ?(?=[\w(])"),
    "semicolon": re.compile(r";"),
    "bold-label": re.compile(r"\*\*[^*\n]+?[:：]\s*\*\*|\*\*[^*\n]+?\*\*\s*[:：]"),
    "mid-colon": re.compile(r"[:：](?=[ \t]+[^\s|])"),
    "etc": re.compile(r"(?:(?<=\s)|^)등(?=$|[\s,.)]|을|이|의|으로|에|과|와|도|만|은)"),
    "minimizer": re.compile(r"면 (?:된다|됩니다|돼)|간단히|간단하게|쉽게|단순히"),
    "past-tense": re.compile(r"[았었였했됐](?:다|고|으며|으나|지만|는데|던|습니다|어요)"),
    "date-no-year": re.compile(
        r"(?<![\d-])(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\d|3[01])(?![\d-])|(?<!년 )(?<!\d)\d{1,2}월 \d{1,2}일"
    ),
    "argo-cd": re.compile(r"Argo CD"),
}
VAGUE_LINK_TEXT = re.compile(
    r"^(?:\d{4}-\d{2}-\d{2}(?:\s*기록)?|여기|이곳|링크|이 문서|문서|기록|런북|here|link|this)$",
    re.IGNORECASE,
)

FENCE = re.compile(r"^\s{0,3}(`{3,}|~{3,})")
INLINE_CODE = re.compile(r"(`+)(.+?)\1")
LINK = re.compile(r"!?\[([^\]]*)\]\(\s*<?([^)\s>]*)>?(?:\s+\"[^\"]*\")?\s*\)")
REF_DEF = re.compile(r"^\s{0,3}\[[^\]]+\]:\s+<?(\S+?)>?(?:\s+\"[^\"]*\")?\s*$")
AUTOLINK = re.compile(r"<[a-zA-Z][a-zA-Z0-9+.-]*:[^\s>]*>")
BARE_URL = re.compile(r"\b(?:https?|ftp)://[^\s)>\]]+")
HEADING = re.compile(r"^\s{0,3}(#{1,6})\s+(.*?)(?:\s+#+)?\s*$")
TABLE_RULE = re.compile(r"^[\s|:\-]+$")
SCHEME = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*:")


@dataclass
class Link:
    line: int
    text: str
    target: str


@dataclass
class Doc:
    path: str
    lines: list
    links: list
    headings: list


@dataclass
class Finding:
    path: str
    line: int
    rule: str
    detail: str


def strip_markdown(raw_lines):
    clean, links, headings = [], [], []
    in_fence = None
    in_comment = False
    for number, raw in enumerate(raw_lines, 1):
        line = raw
        if in_fence:
            fence = FENCE.match(line)
            if fence and fence.group(1)[0] == in_fence[0] and len(fence.group(1)) >= len(in_fence):
                in_fence = None
            clean.append("")
            continue
        if not in_comment:
            fence = FENCE.match(line)
            if fence:
                in_fence = fence.group(1)
                clean.append("")
                continue
        kept = []
        rest = line
        while rest:
            if in_comment:
                end = rest.find("-->")
                if end < 0:
                    rest = ""
                else:
                    in_comment = False
                    rest = rest[end + 3:]
            else:
                start = rest.find("<!--")
                if start < 0:
                    kept.append(rest)
                    rest = ""
                else:
                    kept.append(rest[:start])
                    in_comment = True
                    rest = rest[start + 4:]
        line = "".join(kept)

        heading = HEADING.match(line)
        if heading:
            headings.append(LINK.sub(lambda m: m.group(1), heading.group(2)))

        line = INLINE_CODE.sub("C", line)
        ref = REF_DEF.match(line)
        if ref:
            links.append(Link(number, "", ref.group(1)))
            clean.append("")
            continue
        for match in LINK.finditer(line):
            links.append(Link(number, match.group(1).strip(), match.group(2)))
        line = LINK.sub(link_text, line)
        line = AUTOLINK.sub("", line)
        line = BARE_URL.sub("", line)
        clean.append(line)
    return clean, links, headings


def link_text(match):
    text = match.group(1)
    return "C" if "/" in text and not re.search(r"\s", text) else text


def slugs(headings):
    seen = Counter()
    result = set()
    for text in headings:
        base = re.sub(r"[^\w\- ]", "", text.strip().lower()).replace(" ", "-")
        slug = base if seen[base] == 0 else f"{base}-{seen[base]}"
        seen[base] += 1
        result.add(slug)
    return result


def load(path):
    with open(path, encoding="utf-8") as handle:
        raw_lines = handle.read().split("\n")
    clean, links, headings = strip_markdown(raw_lines)
    return Doc(path, clean, links, headings)


def is_frozen(path):
    match = FROZEN_RECORD.match(path)
    return bool(match) and match.group(1) <= FROZEN_THROUGH


def check_links(doc, root, slug_cache):
    findings = []
    for link in doc.links:
        target = link.target
        if not target or SCHEME.match(target) or target.startswith("//"):
            continue
        path_part, _, anchor = target.partition("#")
        path_part = unquote(path_part)
        if not path_part:
            resolved = doc.path
        elif path_part.startswith("/"):
            resolved = os.path.normpath(os.path.join(root, path_part.lstrip("/")))
        else:
            resolved = os.path.normpath(os.path.join(os.path.dirname(doc.path), path_part))
        if not os.path.exists(resolved):
            findings.append(Finding(doc.path, link.line, "broken-link", target))
            continue
        if not anchor or not resolved.endswith(".md") or os.path.isdir(resolved):
            continue
        if resolved not in slug_cache:
            slug_cache[resolved] = slugs(load(resolved).headings)
        anchor = unquote(anchor)
        if anchor not in slug_cache[resolved] and anchor.lower() not in slug_cache[resolved]:
            findings.append(Finding(doc.path, link.line, "broken-anchor", target))
    return findings


def check_style(doc):
    findings = []
    rules = dict(STYLE_RULES)
    if not PROCEDURE_DOC.match(doc.path):
        del rules["past-tense"]
    for number, line in enumerate(doc.lines, 1):
        if not line.strip() or TABLE_RULE.match(line):
            continue
        masked = STYLE_RULES["bold-label"].sub(" ", line)
        for rule, pattern in rules.items():
            subject = masked if rule == "mid-colon" else line
            for match in pattern.finditer(subject):
                findings.append(Finding(doc.path, number, rule, match.group(0)))
    for link in doc.links:
        if VAGUE_LINK_TEXT.match(link.text):
            findings.append(Finding(doc.path, link.line, "vague-link", link.text))
    return findings


def tracked_docs():
    output = subprocess.run(
        ["git", "ls-files", "-z", "--", "*.md", ".github/pull_request_template.md"],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    return sorted({path for path in output.split("\0") if path})


def main():
    parser = argparse.ArgumentParser(description="Markdown 문서의 링크와 문체를 검사한다.")
    parser.add_argument("paths", nargs="*", help="검사할 파일. 없으면 git이 추적하는 모든 .md 파일")
    parser.add_argument("--strict", action="store_true", help="문체 규칙 위반도 오류로 처리한다")
    parser.add_argument("--verbose", action="store_true", help="문체 위반을 줄마다 출력한다")
    args = parser.parse_args()

    root = subprocess.run(
        ["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True
    ).stdout.strip() or os.getcwd()
    if not args.paths:
        os.chdir(root)
        root = "."
    paths = [os.path.normpath(p) for p in args.paths] or tracked_docs()

    slug_cache = {}
    errors, style = [], []
    for path in paths:
        doc = load(path)
        errors += check_links(doc, root, slug_cache)
        if not is_frozen(path):
            style += check_style(doc)

    for finding in errors:
        print(f"{finding.path}:{finding.line}: {finding.rule}: {finding.detail}")
    if args.verbose or args.strict:
        for finding in style:
            print(f"{finding.path}:{finding.line}: {finding.rule}: {finding.detail}")

    per_file = defaultdict(Counter)
    for finding in style:
        per_file[finding.path][finding.rule] += 1
    print("style findings per file (report only):" if not args.strict else "style findings per file:")
    for path in sorted(per_file):
        counts = ", ".join(f"{rule} {count}" for rule, count in sorted(per_file[path].items()))
        print(f"  {path}: {counts}")
    totals = Counter(finding.rule for finding in style)
    print("style findings per rule: " + (", ".join(f"{r} {c}" for r, c in sorted(totals.items())) or "none"))
    print(f"{len(paths)} files, {len(errors)} link errors, {len(style)} style findings")

    if errors or (args.strict and style):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
