#!/usr/bin/env bash
# Régénère docs/rapport.pdf : diagrammes .d2 -> .svg -> .pdf, puis compilation LaTeX.
# Dépendances : d2, rsvg-convert, pdflatex (avec le support français babel-french).
set -euo pipefail

cd "$(dirname "$0")/.."
DIAG=docs/diagrams
DOC=docs

for bin in d2 rsvg-convert pdflatex; do
  command -v "$bin" >/dev/null || { echo "manque : $bin" >&2; exit 1; }
done

echo "[1/3] Rendu des diagrammes D2"
declare -A LAYOUT=( [architecture]=elk [remediation]=dagre [chaine-preuve]=dagre )
for name in "${!LAYOUT[@]}"; do
  D2_LAYOUT="${LAYOUT[$name]}" d2 --pad 20 "$DIAG/$name.d2" "$DIAG/$name.svg"
  rsvg-convert -f pdf -o "$DIAG/$name.pdf" "$DIAG/$name.svg"
done

echo "[2/3] Compilation LaTeX (2 passes)"
cd "$DOC"
for _ in 1 2; do
  pdflatex -interaction=nonstopmode -halt-on-error rapport.tex >/dev/null
done

echo "[3/3] Nettoyage des fichiers auxiliaires"
rm -f rapport.aux rapport.log rapport.toc rapport.out

echo "OK : docs/rapport.pdf ($(du -h rapport.pdf | cut -f1))"
