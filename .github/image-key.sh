#!/bin/sh
# Hash of everything CI builds and tests (Markdown excluded). CI tags each tested image with
# it, so identical content is never tested or built twice and releases only re-tag.
git ls-files -s storagebox tests .github/image-key.sh .github/workflows/ci.yaml |
  grep -v '\.md$' | sha256sum | cut -c1-32
