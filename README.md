# QOQORO Math Verifier

[![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.24623091.svg)](https://doi.org/10.5281/zenodo.24623091)

This repository accompanies Tristofani Agasta’s preprint, *Exact Engines, Independent Oracles: A College-Level Mathematical Framework and Computer Algebra Software for Low-Cost Inference*. The study audits QOQORO Solve and presents a Nim command-line workflow and an independent numeric oracle for checking computer algebra results.

The deployed engine labeled 15 wrong answers on a 188-problem set and 8 wrong answers on its 56 web examples as verified. The rebuilt engine answered all problems in both sets correctly, and the oracle rejected all 443 tested corruptions. The paper describes a planned end-to-end study with a language model.

## Source and benchmark data

[Download the source archive](./qoqoro-math-verifier.zip) and extract it to access both Nim engines, the independent oracle, the CLI harnesses, the benchmark inputs and results, and the LaTeX manuscript. The archive includes build and reproduction instructions.

## Cite the preprint

Agasta, T. (2026). *Exact Engines, Independent Oracles: A College-Level Mathematical Framework and Computer Algebra Software for Low-Cost Inference* (Version 1). Zenodo. https://doi.org/10.5281/zenodo.24623091

