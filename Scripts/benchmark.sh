#!/bin/sh
# Repeats the measurements of BENCHMARKS.md.
#
#   Scripts/benchmark.sh                    our own questions, SciFact and NFCorpus
#   Scripts/benchmark.sh own                only our own questions, which need no download
#   Scripts/benchmark.sh scifact arguana    these test sets of BEIR
#
# OLLAMA=http://127.0.0.1:11434 says where Ollama listens, if it is not there.
# VERSION=python measures the Python version instead of the Swift one.
#
# The test sets are downloaded from the BEIR project into .build/benchmark-data. They are not part of this
# repository, and each has its own terms: BENCHMARKS.md names them. Read them before you use the data for more.
set -eu
cd "$(dirname "$0")/.."

ollama_at="${OLLAMA:-http://127.0.0.1:11434}"
data=".build/benchmark-data"
[ $# -eq 0 ] && set -- own scifact nfcorpus

for name in "$@"; do
    [ "$name" = own ] && continue
    case "$name" in *[!a-z0-9-]*) echo "benchmark: \"$name\" is no name of a test set." >&2; exit 1 ;; esac
    if [ ! -f "$data/$name/corpus.jsonl" ]; then
        mkdir -p "$data"
        echo "Downloading $name from the BEIR project ..." >&2
        curl --fail --location --silent --show-error -o "$data/$name.zip" \
            "https://public.ukp.informatik.tu-darmstadt.de/thakur/BEIR/datasets/$name.zip"
        unzip -q -o "$data/$name.zip" -d "$data"
        rm "$data/$name.zip"
    fi
done

if [ "${VERSION:-swift}" = python ]; then
    "${PYTHON:-python3}" Python/benchmark.py --ollama "$ollama_at" --data "$data" "$@"
else
    swift run -c release benchmark --ollama "$ollama_at" --data "$data" "$@"
fi
