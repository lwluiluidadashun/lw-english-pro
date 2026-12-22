/// 资料库列表与右下角「导入视频/音频」悬浮按钮的布局口径。
///
/// 悬浮按钮挂在 Scaffold 上（固定不随列表滚），列表滚到底时最后一条会落在
/// 按钮覆盖区，右侧 ⋮ 菜单点不到。两道修补：
/// ① 列表底部留白必须盖过 extended FAB（高约 56dp）+ Scaffold 默认边距 16dp；
/// ② 向下滚时把按钮收起来，向上滚或回到顶部再显。
library;

/// 列表底部为悬浮按钮预留的空间（dp）。
/// 56 + 16 = 72 是下限；留 96 让最后一条卡片与 ⋮ 菜单完全露出。
const double kLibraryListBottomPadding = 96.0;

/// 按滚动方向决定悬浮按钮是否显示。
///
/// [scrollingDown] 为 UserScrollNotification.direction == ScrollDirection.reverse；
/// [pixels] 是当前滚动位置，到顶（含 overscroll 负值）强制显示，保证入口永远找得到。
bool fabVisibleOnScroll({required bool scrollingDown, required double pixels}) =>
    pixels <= 0 || !scrollingDown;
