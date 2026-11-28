#!/bin/sh
set -eu
./configure --target-os=mingw32 --arch=x86_64 --disable-everything --disable-autodetect --disable-network --disable-doc --disable-debug --disable-x86asm --disable-ffplay --disable-gpl --disable-nonfree --disable-version3 --enable-mediafoundation --enable-ffmpeg --enable-ffprobe --enable-protocol=file,pipe --enable-demuxer=mov,matroska,avi,asf,mpegps,mpegts,flv,h264,hevc --enable-muxer=mp4,matroska,avi,null,rawvideo,image2pipe --enable-parser=h264,hevc,mpeg4video,mpegvideo,mpegaudio,aac,aac_latm,ac3,vc1,vp9,av1 --enable-decoder=h264,hevc,mpeg4,mpeg1video,mpeg2video,mjpeg,png,rawvideo,vp8,vp9,av1,vc1,wmv1,wmv2,wmv3,msmpeg4v1,msmpeg4v2,msmpeg4v3,h263,flv,qtrle,dvvideo,aac,aac_latm,mp3,mp2,ac3,eac3,flac,alac,vorbis,opus,wmav1,wmav2,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s24be,pcm_s32le,pcm_f32le,pcm_u8,pcm_mulaw,pcm_alaw --enable-encoder=h264_mf,mpeg4,aac,rawvideo,mjpeg --enable-filter=scale,format,aformat,aresample,null,anull,transpose,vflip,hflip,pad,setsar,rotate,trim,atrim,setpts,asetpts,fps --enable-bsf=aac_adtstoasc,extract_extradata,h264_mp4toannexb,hevc_mp4toannexb,vp9_superframe
# Minimal software decoding omits D3D11VA. The MF encoder still uses these SDK type declarations.
sed -i 's/^#if CONFIG_D3D11VA$/#if defined(_WIN32)/' libavcodec/mfenc.c
make V=1 -j6 ffmpeg.exe ffprobe.exe
strip ffmpeg.exe ffprobe.exe
