# Model development and profiling

Keep model selection notes, small manifests, conversion tools and repeatable benchmarks here. Separate local vision and local SLM work when experiments begin. Capture the model, tokenizer, preprocessing and runtime versions needed to reproduce a result. Store model weights and generated conversion outputs externally.

The app-side inference interfaces belong in [croptimum_local_ai](../packages/croptimum_local_ai/README.md).

[disease_classifier](disease_classifier/README.md) converts and verifies the public disease classifier used in phase 1.
The [pest reference bank](pest/references.f16) is a pinned 2.35 MB binary of 1,530 precomputed descriptors from the INT8 ConvNeXt-Tiny benchmark. It contains numeric vectors without the source photos. Rows are grouped by zero-based IP102 class ID, with 15 references per class and 768 little-endian FP16 values per reference. Keeping the bank in Git lets contributors use the same verification inputs as the benchmark without rebuilding it from IP102 images. The setup script verifies the bank and the matching ONNX model against their pinned hashes. Update the pair together when changing the feature extractor or preprocessing.
