// SPDX-License-Identifier: Apache-2.0
//
// Link-and-run smoke test for a static libktx build. Every call below pulls in
// code from a different part of the merged archive (libktx itself, dfdutils,
// Basis Universal), so an incomplete archive shows up as a link error.
// When the target cannot run on the build machine (cross builds) the program is
// only built, which still proves the archive links.

#include <ktx.h>
#include <vkformat_enum.h>
#include <dfd.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>

static int fail(const char* what, KTX_error_code rc) {
    std::fprintf(stderr, "FAIL: %s: %s (%d)\n", what, ktxErrorString(rc), static_cast<int>(rc));
    return 1;
}

int main() {
    // Reading: must reject empty input without crashing.
    ktxTexture* none = nullptr;
    KTX_error_code rc = ktxTexture_CreateFromMemory(nullptr, 0, KTX_TEXTURE_CREATE_NO_FLAGS, &none);
    if (rc == KTX_SUCCESS) {
        std::fprintf(stderr, "FAIL: empty input was accepted\n");
        return 1;
    }

    // dfdutils API shipped in dfd.h must link too.
    uint32_t* dfd = vk2dfd(VK_FORMAT_R8G8B8A8_UNORM);
    if (dfd == nullptr || getDFDNumComponents(dfd) != 4) {
        std::fprintf(stderr, "FAIL: vk2dfd\n");
        return 1;
    }
    std::free(dfd);

    // Writing: build a small RGBA8 KTX2 texture (uses dfdutils).
    constexpr std::uint32_t kSize = 32;
    ktxTextureCreateInfo info{};
    info.vkFormat = VK_FORMAT_R8G8B8A8_UNORM;
    info.baseWidth = kSize;
    info.baseHeight = kSize;
    info.baseDepth = 1;
    info.numDimensions = 2;
    info.numLevels = 1;
    info.numLayers = 1;
    info.numFaces = 1;
    info.isArray = KTX_FALSE;
    info.generateMipmaps = KTX_FALSE;

    ktxTexture2* tex = nullptr;
    rc = ktxTexture2_Create(&info, KTX_TEXTURE_CREATE_ALLOC_STORAGE, &tex);
    if (rc != KTX_SUCCESS) return fail("ktxTexture2_Create", rc);

    static std::uint8_t pixels[kSize * kSize * 4];
    for (std::uint32_t y = 0; y < kSize; ++y) {
        for (std::uint32_t x = 0; x < kSize; ++x) {
            std::uint8_t* p = &pixels[(y * kSize + x) * 4];
            p[0] = static_cast<std::uint8_t>(x * 8);
            p[1] = static_cast<std::uint8_t>(y * 8);
            p[2] = static_cast<std::uint8_t>((x + y) * 4);
            p[3] = 255;
        }
    }
    rc = ktxTexture_SetImageFromMemory(ktxTexture(tex), 0, 0, 0, pixels, sizeof(pixels));
    if (rc != KTX_SUCCESS) return fail("ktxTexture_SetImageFromMemory", rc);

    // Encoding: exercises the Basis Universal encoder merged into the archive.
    rc = ktxTexture2_CompressBasis(tex, 128);
    if (rc != KTX_SUCCESS) return fail("ktxTexture2_CompressBasis", rc);

    ktxTexture_Destroy(ktxTexture(tex));
    std::puts("OK: static libktx smoke test passed");
    return 0;
}
