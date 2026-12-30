#!/bin/zsh
# 下载并编译 llama.cpp v1.2.0 静态库到 vendor/llama。需要 cmake 和 ninja（brew install cmake ninja）。
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p build vendor/llama/{lib,include}
if [[ ! -f build/llama.tgz ]]; then      # 先下到临时名，中断后不会留下半个文件
  curl -fL --retry 5 -o build/llama.tgz.part https://github.com/ggml-org/llama.cpp/archive/refs/tags/v1.2.0.tar.gz
  mv build/llama.tgz.part build/llama.tgz
fi
echo "37b7738ab4410424bc0534720c39b9cfd0157f2ee99f971b2428f512c386f895  build/llama.tgz" | shasum -a 256 -c
rm -rf build/llama; mkdir build/llama; tar xzf build/llama.tgz -C build/llama --strip-components 1
B=build/llama/b
# 去掉编译产物里的本机路径（会包含用户名）。
MAP="-ffile-prefix-map=$PWD/="
cmake -S build/llama -B $B -G Ninja -DCMAKE_C_FLAGS="$MAP" -DCMAKE_CXX_FLAGS="$MAP" -DCMAKE_OBJC_FLAGS="$MAP" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DBUILD_SHARED_LIBS=OFF \
  -DGGML_METAL_EMBED_LIBRARY=ON -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=OFF -DLLAMA_OPENSSL=OFF
cmake --build $B -j 6 --target mtmd
cp $B/ggml/src/{libggml,libggml-base,libggml-cpu}.a $B/ggml/src/ggml-blas/libggml-blas.a $B/ggml/src/ggml-metal/libggml-metal.a \
   $B/src/libllama.a $B/tools/mtmd/libmtmd.a $B/vendor/hash/libvendor-hash.a $B/vendor/wuffs/libvendor-wuffs.a vendor/llama/lib/
cp build/llama/include/*.h build/llama/ggml/include/*.h build/llama/tools/mtmd/{mtmd,mtmd-helper}.h vendor/llama/include/
