# 网站素材

- `app-icon.png`：复制自仓库已有的 `assets/brand/Manjian.iconset/icon_128x128@2x.png`，未重绘品牌。
- `sample-comic.webp`：本次用内置 image_gen 工具生成的原创虚构漫画示例，再按网页显示尺寸编码为 WebP。只用于清楚标识的界面模拟，不是应用内置漫画，也不冒充真实软件截图。原始生成图片由生成工具留存。
- 其他功能示意图位于 `docs/media/`，构建时复制到静态目录；全部为自包含 SVG，可改用实机截图。

## 漫画示例完整提示词

```text
Use case: illustration-story. Asset type: original fictional comic page used only as sample artwork inside clearly labeled UI mockups for a macOS comic-reading and annotation app, Manjian. Primary request: draw an elegant monochrome manga page about a quiet bookshop after the rain. Portrait page, approximately 2:3 aspect ratio. Six distinct panels with generous clean ivory gutters: one wide establishing view of a small old bookshop on a calm rainy city street; close-up of rain drops on the shop window; a solitary adult reader seated by that window; a hand opening an illustrated book; shelves and a resting cat; a reflective final view of the street as clouds clear. Delicate precise ink lines, expressive architectural details, refined black and gray screen tones, strong quiet composition, off-white paper. No words, no lettering, no captions, no speech balloons, no logos, no watermarks. Original invented story, no identifiable existing characters or published manga. The artwork should remain legible when shown as a small reading page in a software screenshot.
```

配图制作不改变应用资源或用户漫画。替换真实截图的方法见 `docs/screenshots.md`。
