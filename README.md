# QOQORO Math Verifier

[![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.24623091.svg)](https://doi.org/10.5281/zenodo.24623091)

This repository accompanies Tristofani Agasta’s preprint, *Exact Engines, Independent Oracles: A College-Level Mathematical Framework and Computer Algebra Software for Low-Cost Inference*. The study audits QOQORO Solve and presents a Nim command-line workflow and an independent numeric oracle for checking computer algebra results.

The deployed engine labeled 15 wrong answers on a 188-problem set and 8 wrong answers on its 56 web examples as verified. The rebuilt engine answered all problems in both sets correctly, and the oracle rejected all 443 tested corruptions. The paper describes a planned end-to-end study with a language model.

## Source and benchmark data

| Component | Contents |
| --- | --- |
| [QOQORO Solve](QOQORO_Solve/) | Nim calculus and exact linear algebra engines, web interface, and CLI |
| [Independent oracle](QOQORO_Solve/agent-harness/src/oracle.nim) | Numeric verification used in the audit |
| [QOQORO Mechanics](QOQORO_Mechanics/) | Exact symbolic statics solver and CLI |
| [CLI-Anything for Nim](cli-anything-nim/) | Shared command-line harness library |
| [Benchmark data](data/) | Audit results, timings, and mutation results |
| [Manuscript](paper/) | PDF, LaTeX source, and references |

For build and reproduction commands, see the [Solve harness README](QOQORO_Solve/agent-harness/README.md).

## Cite the preprint

Agasta, T. (2026). *Exact Engines, Independent Oracles: A College-Level Mathematical Framework and Computer Algebra Software for Low-Cost Inference* (Version 1). Zenodo. https://doi.org/10.5281/zenodo.24623091

