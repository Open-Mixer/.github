# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# samplv1 1.5.2, which contains the scheduler teardown fix we sent (rncbc/samplv1#50, merge commit 14e64f7), so no
# patch carries it any more. Fedora ships 0.9.91 (Fedora 44) and 1.4.2 (Fedora 45), neither with it. The packages keep
# Fedora's names, samplv1 and lv2-samplv1, and the Release sorts above Fedora's and above a stock 1.5.2-1, so dnf
# upgrades them in place.

%global namespace org.rncbc
# the commit of upstream's v1.5.2 tag, as .github/pins.txt pins it
%global commit0 5a8152de26bf19acc4e45d42a69d97b3a2c300f9

Name: samplv1
Version: 1.5.2
Release: 1.omx%{?dist}
Summary: A polyphonic sampler synthesizer with stereo fx
License: GPL-2.0-or-later
URL: https://%{name}.sourceforge.io/
Source0: https://github.com/rncbc/%{name}/archive/refs/tags/v%{version}/%{name}-%{version}.tar.gz
# Fedora's: keep the binaries unstripped so debuginfo is made
Patch0: %{name}-nostrip.patch

BuildRequires: cmake
BuildRequires: gcc-c++
BuildRequires: cmake(Qt6Core)
BuildRequires: cmake(Qt6Gui)
BuildRequires: cmake(Qt6Widgets)
BuildRequires: cmake(Qt6Xml)
BuildRequires: cmake(Qt6LinguistTools)
BuildRequires: cmake(Qt6Svg)
BuildRequires: pkgconfig(alsa)
BuildRequires: pkgconfig(jack)
BuildRequires: pkgconfig(liblo)
BuildRequires: pkgconfig(lv2)
BuildRequires: pkgconfig(sndfile)
BuildRequires: pkgconfig(fftw3f)
BuildRequires: pkgconfig(rubberband)
BuildRequires: desktop-file-utils
BuildRequires: libappstream-glib
Requires: hicolor-icon-theme

%description
%{name} is a polyphonic sampler synthesizer with stereo fx.

%package -n lv2-%{name}
Summary: An LV2 port of %{name}
Requires: lv2 >= 1.8.1

%description -n lv2-%{name}
An LV2 plugin of %{name}.

%prep
%autosetup -p1

%build
# 1.5.x looks for libjack.so in pkg-config's libdir; pipewire-jack keeps it in its -L directory
jack_lib=$(find $(pkg-config --libs-only-L jack | sed 's/-L//g') %{_libdir} -maxdepth 1 -name libjack.so | head -n 1)
%cmake -DJACK_LIBRARY="$jack_lib"
%cmake_build

%install
%cmake_install
chmod +x %{buildroot}%{_libdir}/lv2/%{name}.lv2/%{name}.so

%check
desktop-file-validate %{buildroot}%{_datadir}/applications/%{namespace}.%{name}.desktop
appstream-util validate-relax --nonet %{buildroot}%{_metainfodir}/%{namespace}.%{name}.metainfo.xml

%files
%doc README
%license LICENSE
%{_datadir}/applications/%{namespace}.%{name}.desktop
%{_datadir}/icons/hicolor/*/*/*
%{_bindir}/%{name}_jack
%{_datadir}/mime/packages/%{namespace}.%{name}.xml
%{_mandir}/man1/%{name}.1*
%{_mandir}/fr/man1/%{name}.1*
%{_metainfodir}/%{namespace}.%{name}.metainfo.xml
%{_datadir}/%{name}

%files -n lv2-%{name}
%doc README
%license LICENSE
%{_libdir}/lv2/%{name}.lv2/

%changelog
* Mon Dec 07 2026 Pau Aliagas <linuxnow@gmail.com> - 1.5.2-1.omx
- 1.5.2, which contains the scheduler teardown fix (14e64f7); the patch is dropped

* Wed Nov 11 2026 Pau Aliagas <linuxnow@gmail.com> - 1.5.1-1.omx
- 1.5.1, with the scheduler teardown fix merged upstream as 14e64f7
