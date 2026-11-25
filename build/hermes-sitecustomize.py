# Installed by lucoa (Dockerfile) into the site-packages of Hermes's Python. shutil's copy2/copytree copy every
# extended attribute, including security.selinux. Under rootless Podman on an
# SELinux host, the image's files carry the running container's private MCS
# label, so Hermes's copies of its bundled skills into the home volume would
# keep it and be unreadable to the next container (or a backup container).
# Skip that one attribute; new files then take the volume's label.
import errno
import os
import shutil


def _copyxattr(src, dst, *, follow_symlinks=True):
    try:
        names = os.listxattr(src, follow_symlinks=follow_symlinks)
    except OSError as e:
        if e.errno not in (errno.ENOTSUP, errno.ENODATA, errno.EINVAL):
            raise
        return
    for name in names:
        if name == "security.selinux":
            continue
        try:
            value = os.getxattr(src, name, follow_symlinks=follow_symlinks)
            os.setxattr(dst, name, value, follow_symlinks=follow_symlinks)
        except OSError as e:
            if e.errno not in (errno.EPERM, errno.ENOTSUP, errno.ENODATA,
                               errno.EINVAL, errno.EACCES):
                raise


if hasattr(shutil, "_copyxattr"):
    shutil._copyxattr = _copyxattr
