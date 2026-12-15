# Third-party dependencies

The [MIT license](LICENSE) covers the helper. The build downloads these components under their own terms. Exact URLs and SHA-256 hashes are pinned in [build.sh](build.sh).

| Component | Purpose | Upstream terms |
| --- | --- | --- |
| [sherpa-onnx v1.12.39](https://github.com/k2-fsa/sherpa-onnx/releases/tag/v1.12.39) | C API and Apple silicon static libraries | [Apache 2.0](https://github.com/k2-fsa/sherpa-onnx/blob/v1.12.39/LICENSE) |
| [English GigaSpeech Zipformer 3.3M](https://k2-fsa.github.io/sherpa/onnx/kws/pretrained_models/index.html) | Keyword spotting, 2024-01-01 model | Apache 2.0 per the model README in the [upstream archive](https://github.com/k2-fsa/sherpa-onnx/releases/tag/kws-models) |
| [ONNX Runtime 1.24.4](https://github.com/microsoft/onnxruntime/tree/v1.24.4) | Inference runtime included with the static libraries | [MIT](https://github.com/microsoft/onnxruntime/blob/v1.24.4/LICENSE) and [third-party notices](https://github.com/microsoft/onnxruntime/blob/v1.24.4/ThirdPartyNotices.txt) |

The sherpa-onnx archive also contains static libraries for components including Kaldi, OpenFst, KissFFT, PortAudio and SentencePiece. The table lists the primary dependencies only.

The build copies the model README, sherpa-onnx and ONNX Runtime license texts, and ONNX Runtime notices into the app's Resources directory. Anyone distributing a compiled bundle should review all linked components and required notices first. This repository distributes source only. ChatGPT and Skydive are separate products from OpenAI.
