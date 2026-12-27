#!/usr/bin/env bash
# 恢复 iOS 引擎与 XCTest 资源。应用包只嵌入引擎和 VAD，SenseVoice 由用户按需下载。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -r "$TMP"' EXIT
RELEASES="https://github.com/k2-fsa/sherpa-onnx/releases/download"
RESOURCES="$ROOT/TestResources"
VOICE="$RESOURCES/SenseVoice"
MODEL=c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51
TOKENS=f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc
SAMPLE=b77f1794fe374a0ba1ee1dc458bfaf9349496cbbfc32780c50ba3c5a7ad8e373
VAD=9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6

verify() {
    local digest
    digest="$(shasum -a 256 "$1" | cut -d' ' -f1)"
    if [[ "$digest" != "$2" ]]; then
        echo "SHA-256 校验失败，文件为 $1" >&2
        exit 1
    fi
}

download() {
    curl --fail --silent --show-error --location --retry 3 --output "$2" "$1"
}

if [[ ! -d "$ROOT/Vendor/SherpaOnnxC.xcframework" ]]; then
    echo "下载 sherpa-onnx 2.0.4 iOS XCFramework"
    download "$RELEASES/xcframework/sherpa-onnx-v2.0.4-ios-shared-onnxruntime-static.xcframework.zip" "$TMP/sherpa.zip"
    verify "$TMP/sherpa.zip" 0b32e79eb69e2bca443ec173a84045e91415293eb772abc64822097f0d5d5c15
    unzip -q "$TMP/sherpa.zip" -d "$TMP"
    mkdir -p "$ROOT/Vendor"
    mv "$TMP/SherpaOnnxC.xcframework" "$ROOT/Vendor/"
fi

mkdir -p "$VOICE"
if [[ ! -f "$VOICE/model.int8.onnx" || ! -f "$VOICE/tokens.txt" || ! -f "$VOICE/test.wav" ]]; then
    echo "下载 SenseVoice int8 测试模型、词表和中文样音"
    NAME=sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17
    download "$RELEASES/asr-models/$NAME.tar.bz2" "$TMP/sv.tar.bz2"
    tar xjf "$TMP/sv.tar.bz2" -C "$TMP"
    SRC="$TMP/$NAME"
    verify "$SRC/model.int8.onnx" "$MODEL"
    verify "$SRC/tokens.txt" "$TOKENS"
    verify "$SRC/test_wavs/zh.wav" "$SAMPLE"
    cp -n "$SRC/model.int8.onnx" "$SRC/tokens.txt" "$VOICE/"
    cp -n "$SRC/test_wavs/zh.wav" "$VOICE/test.wav"
fi
if [[ ! -f "$RESOURCES/silero_vad.onnx" ]]; then
    echo "下载 Silero VAD"
    download "$RELEASES/asr-models/silero_vad.onnx" "$TMP/silero_vad.onnx"
    verify "$TMP/silero_vad.onnx" "$VAD"
    mv "$TMP/silero_vad.onnx" "$RESOURCES/"
fi
verify "$VOICE/model.int8.onnx" "$MODEL"
verify "$VOICE/tokens.txt" "$TOKENS"
verify "$VOICE/test.wav" "$SAMPLE"
verify "$RESOURCES/silero_vad.onnx" "$VAD"
echo "测试资源校验通过"
