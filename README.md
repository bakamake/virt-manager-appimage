# virt-manager AppImage

从 [virt-manager](https://github.com/virt-manager/virt-manager) 上游源码构建，用 [Anylinux-AppImages](https://github.com/pkgforge-dev/Anylinux-AppImages) 的 quick-sharun 打包，自带 Python 与 PyGObject，不依赖宿主机 `python3`。

在已配置 `archbox` 的环境中执行：

```sh
./build-virt-manager.sh
```

产物生成在本目录。AppImage 作为 GitHub Release 附件发布，不加入 Git 仓库。
