# model-manager/

`models.json`: pinned model files (Hugging Face repo + revision, exact size,
sha256) and the sets needed per mode (`t2v-min`, `ref2v-min`, `audio`).
`scripts/download-models.sh --list` shows them; downloads are resumable and
verified. Transfer to the device happens in Phase 2, once persistent storage exists.
