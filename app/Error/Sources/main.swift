import AppKit
import MetalKit
import AVFoundation
import Foundation
import UniformTypeIdentifiers
import Darwin
import CoreMedia
import CoreVideo
import AudioToolbox
#if ERROR_SPARKLE
import Sparkle
#endif

struct Params {
    var time: Float
    var speed: Float
    var turbulence: Float
    var scale: Float
    var aspect: Float
    var mode: Int32
    var mouseX: Float
    var mouseY: Float
    var mouseDown: Float
    var mouseActive: Float
    var nextMode: Int32
    var blend: Float
    var fadeSeconds: Float
    var fadeRed: Float
    var fadeGreen: Float
    var fadeBlue: Float
    var exposure: Float = 0
    var saturation: Float = 1
    var hue: Float = 0
    var contrast: Float = 1
    var threshold: Float = 0
    var sharpness: Float = 0
    var pixelation: Float = 1
    var halftoneSize: Float = 12
    var halftoneShape: Float = 0
    var halftoneGrid: Float = 0
    var colorLow: Float = 0
    var colorHigh: Float = 1
    var audioReactive: Float = 0
    var audioVolume: Float = 0
    var audioBass: Float = 0
    var audioMid: Float = 0
    var audioTreble: Float = 0
    var pointerEnabled: Float = 1
    var sourceMode: Float = 0 // 0 procedural, 1 video, 2 warped video, 3 geometry pass, 4 overlay, 5 warped overlay
    var sourceStrength: Float = 1
    var sourceMirror: Float = 1
    var halftoneEnabled: Float = 0
    var halftoneGain: Float = 1
    var sourceMix: Float = 1
}

let shader = #"""
#include <metal_stdlib>
using namespace metal;
struct VertexOut { float4 position [[position]]; float2 uv; };
struct Params { float time, speed, turbulence, scale, aspect; int mode; float mouseX, mouseY, mouseDown, mouseActive; int nextMode; float blend; float fadeSeconds, fadeRed, fadeGreen, fadeBlue; float exposure,saturation,hue,contrast,threshold,sharpness,pixelation,halftoneSize,halftoneShape,halftoneGrid,colorLow,colorHigh,audioReactive,audioVolume,audioBass,audioMid,audioTreble,pointerEnabled,sourceMode,sourceStrength,sourceMirror,halftoneEnabled,halftoneGain,sourceMix; };
vertex VertexOut vertexMain(uint id [[vertex_id]]) {
    float2 pos[3] = {float2(-1,-1),float2(3,-1),float2(-1,3)};
    VertexOut o; o.position=float4(pos[id],0,1); o.uv=pos[id]*0.5+0.5; return o;
}
float hash2(float2 p) { return fract(sin(dot(p,float2(127.1,311.7)))*43758.5453); }
float noise2(float2 p) {
    float2 i=floor(p), f=fract(p); f=f*f*(3-2*f);
    return mix(mix(hash2(i),hash2(i+float2(1,0)),f.x),mix(hash2(i+float2(0,1)),hash2(i+1),f.x),f.y);
}
float fbm(float2 p) {
    float v=0, a=0.5;
    for(int i=0;i<6;i++) {v+=a*noise2(p); p=float2(p.x*1.6-p.y*1.2,p.x*1.2+p.y*1.6)+13.7; a*=0.5;}
    return v;
}
float2 rot(float2 p,float a) {float c=cos(a),s=sin(a);return float2(c*p.x-s*p.y,s*p.x+c*p.y);}
float3 palette(float v) {return 0.5+0.5*cos(6.2831853*(v+float3(0,0.33,0.67)));}
float field(float2 p,float t,float turb) {
    float2 w=float2(fbm(p*1.3+float2(t*0.13,-t*0.2)),fbm(p*1.3+float2(17.3+t*0.1,8.7)));
    p+=(w-0.5)*2*turb; return fbm(p*2+float2(t*0.15,-t*0.22));
}
float julia(float2 z,float t) {
    float2 c=float2(-0.745+0.08*cos(t*0.13),0.186+0.08*sin(t*0.17));
    float iterations=0;
    for(int i=0;i<160;i++) {z=float2(z.x*z.x-z.y*z.y,2*z.x*z.y)+c;if(dot(z,z)>256)break;iterations+=1;}
    float r=max(length(z),1.0001);
    return iterations+1-log2(max(log2(r),0.0001));
}
float flameHash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float flameNoise2(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f*f*(3.0-2.0*f);

    return mix(
        mix(flameHash21(i), flameHash21(i+float2(1,0)), u.x),
        mix(flameHash21(i+float2(0,1)),
            flameHash21(i+float2(1,1)), u.x),
        u.y
    );
}

float flameFbm(float2 p) {
    float v = 0.0;
    float a = 0.5;

    float2x2 rot = float2x2(
        float2(0.8, -0.6),
        float2(0.6, 0.8)
    );

    for (int i=0; i<6; i++) {
        v += a * flameNoise2(p);
        p = rot * p * 2.03 + 17.13;
        a *= 0.5;
    }

    return v;
}


float3 effectColor(float2 p, float t, float s, float turb, int mode, float aspect) {
    float v=0;
    float3 col=float3(0);
    switch(mode) {
    case 0: {
        float2 q=p*s;
        for(int i=0;i<4;i++) {float2 w=float2(fbm(q+float2(t*0.12,4.1)),fbm(q+float2(9.2,-t*0.14)));q+=(w-0.5)*turb*0.65;q=rot(q,0.17);}
        v=fbm(q*2-float2(0,t*0.2));col=palette(v*0.85+t*0.025);break;
    }
    case 1: {
        float2 q=p*s;float r=length(q);float a=atan2(q.y,q.x);
        a+=t*0.3+turb*3/(0.25+r)*sin(r*2-t*0.3);
        q=float2(cos(a),sin(a))*r;v=field(q*2,t,turb);col=palette(v+t*0.035);break;
    }
    case 2: {
        float2 q=p*s;
        float a=sin(q.x*7+sin(q.y*3+t)*turb-t);
        float b=sin(q.y*9+sin(q.x*4-t*0.7)*turb+t*0.8);
        float c=sin(length(q)*13-t*1.5+a*b*turb);
        v=0.5+(a+b+c)/6;col=palette(v+t*0.02);break;
    }
    case 3: {
        float zoom=exp(-t*0.055);float2 q=rot(p*1.4*zoom/s,t*0.025);
        float it=julia(q,t);v=it*0.035;col=it>=159?float3(0):palette(v+t*0.015);break;
    }
    case 4: {
        float r=max(length(p),0.001),a=atan2(p.y,p.x);
        float2 q=float2(a*2,2/r-t*0.7)*s;
        v=field(q,t*0.2,turb)+0.15*sin(q.y*4);
        col=palette(v+t*0.02)*smoothstep(0,0.15,r);break;
    }
    case 5: {
        float r=length(p),a=atan2(p.y,p.x)+t*0.12;
        float sector=6.2831853/8;
        a=abs(fmod(a+sector*20,sector)-sector*0.5);
        float2 q=float2(cos(a),sin(a))*r*s;
        v=field(q*3,t,turb);col=palette(v+t*0.04);break;
    }
    case 6: {
        float2 q=p*s;v=field(q*2,t,turb)+0.2*sin(q.x*5+t+sin(q.y*4-t));
        col=palette(v+t*0.03);break;
    }
    case 7: {
        float2 q=p*s;float r=length(q),a=atan2(q.y,q.x);
        a+=t*0.25+turb*4/(r+0.3);
        float2 warped=float2(cos(a),sin(a))*r;
        v=field(warped*2,t,turb)+0.15*sin(a*7-r*9+t);
        col=palette(v+t*0.025);break;
    }
    case 8: {
    float2 uv = float2(p.x / aspect, p.y) * 0.5 + 0.5;

    float2 flameP = uv;
    // Metal fragment UV increases upwards; the original compute kernel flips top-down Y.
    float sc = s;

    float2 flow = float2(
        flameP.x * aspect * 3.0,
        flameP.y * 3.0 - t * 0.48
    );

    float2 warp = float2(
        flameFbm(flow * 1.4 + float2(0.0, t*0.11)),
        flameFbm(flow * 1.4 + float2(19.3, -t*0.14))
    );

    flow += (warp - 0.5) * 1.6 * turb;

    float2 warp2 = float2(
        flameFbm(flow * 2.2 + float2(31.2, t*0.17)),
        flameFbm(flow * 2.2 + float2(7.4, -t*0.19))
    );

    flow += (warp2 - 0.5) * 0.65 * turb;

    float n = flameFbm(flow * 2.0 * sc);

    float fine = flameFbm(
        flow * 5.5 * sc +
        float2(t*0.08, -t*0.15)
    );

    float base = flameFbm(float2(
        flameP.x * aspect * 3.5 * sc,
        -t * 0.17
    ));

    float height = 0.42 + base * 0.85;
    height += (n - 0.5) * 0.65 * turb;

    float body = smoothstep(
        0.02, 0.25,
        height - flameP.y
    );

    float density = n * 0.72 + fine * 0.28;

    float tongues = smoothstep(
        0.37, 0.72,
        density + (height-flameP.y)*0.65
    );

    float fire = body * tongues;

    float heat = fire *
        (1.0 - smoothstep(0.12, 1.05, flameP.y));

    float3 black = float3(0.006, 0.001, 0.001);
    float3 darkRed = float3(0.30, 0.008, 0.002);
    float3 red = float3(0.92, 0.055, 0.004);
    float3 orange = float3(1.0, 0.32, 0.015);
    float3 yellow = float3(1.0, 0.77, 0.16);

    float3 color = mix(
        black, darkRed,
        smoothstep(0.02, 0.22, fire)
    );

    color = mix(
        color, red,
        smoothstep(0.18, 0.48, fire)
    );

    color = mix(
        color, orange,
        smoothstep(0.35, 0.78, heat)
    );

    color = mix(
        color, yellow,
        smoothstep(0.68, 0.98, heat)
    );

    float detail = smoothstep(
        0.65, 0.88, fine
    ) * heat * 0.25;

    color += float3(1.0, 0.3, 0.02) * detail;

        col = clamp(color, 0.0, 1.0);
        break;
    }    }
    return clamp(col,0.0,1.0);
}
// Field-level morph: deform a single coordinate domain, interpolate the
// procedural field itself, then shade ONCE. Never blend two RGB images.
// Fire retains its original independent flame implementation at rest.
float2 morphDomain(float2 p, float t, float s, float turb, int mode) {
    float2 q = p*s;
    float r = max(length(q),0.001);
    float angle = atan2(q.y,q.x);
    if (mode == 0) {
        float2 w = float2(fbm(q+float2(t*0.12,4.1)),
                          fbm(q+float2(9.2,-t*0.14)));
        return rot(q+(w-0.5)*turb*0.65,0.17);
    }
    if (mode == 1) {
        angle += t*0.3+turb*3.0/(0.25+r)*sin(r*2.0-t*0.3);
        return float2(cos(angle),sin(angle))*r;
    }
    if (mode == 2) {
        return q+float2(sin(q.y*3.0+t),sin(q.x*4.0-t*0.7))*turb*0.24;
    }
    if (mode == 4) return float2(angle*2.0,2.0/r-t*0.7)*s;
    if (mode == 5) {
        float sector=6.2831853/8.0;
        angle=abs(fmod(angle+sector*20.0,sector)-sector*0.5);
        return float2(cos(angle),sin(angle))*r;
    }
    if (mode == 7) {
        angle += t*0.25+turb*4.0/(r+0.3);
        return float2(cos(angle),sin(angle))*r;
    }
    if (mode == 3) return rot(q*1.4*exp(-t*0.055),t*0.025);
    if (mode == 8) {
        return q+float2(fbm(q*1.4+float2(0,t*0.11)),fbm(q*1.4+float2(19.3,-t*0.14)))*turb*0.4;
    }
    return q;
}
float morphField(float2 q, float t, float turb, int mode) {
    if (mode == 3) return clamp(julia(q,t)/64.0,0.0,1.0);
    if (mode == 8) {
        float2 flow=q*1.5+float2(0,-t*0.48);
        float2 warp=float2(flameFbm(flow*1.4+float2(0,t*0.11)),flameFbm(flow*1.4+float2(19.3,-t*0.14)));
        flow+=(warp-0.5)*1.6*turb;
        float n=flameFbm(flow*2.0);
        float fine=flameFbm(flow*5.5+float2(t*0.08,-t*0.15));
        return clamp(n*0.72+fine*0.28,0.0,1.0);
    }
    if (mode == 2) {
        float a=sin(q.x*7.0+sin(q.y*3.0+t)*turb-t);
        float b=sin(q.y*9.0+sin(q.x*4.0-t*0.7)*turb+t*0.8);
        float c=sin(length(q)*13.0-t*1.5+a*b*turb);
        return 0.5+(a+b+c)/6.0;
    }
    if (mode == 0) return fbm(q*2.0-float2(0,t*0.2));
    if (mode == 6) return field(q*2.0,t,turb)+0.2*sin(q.x*5.0+t+sin(q.y*4.0-t));
    if (mode == 4) return field(q,t*0.2,turb)+0.15*sin(q.y*4.0);
    if (mode == 7) return field(q*2.0,t,turb)+0.15*sin(atan2(q.y,q.x)*7.0-length(q)*9.0+t);
    return field(q*2.0,t,turb);
}
// Continuous endpoint-exact morph. Original effect renderers are evaluated
// at every progress value; no endpoint-only opacity correction is applied.
// The interpolation is in a cylindrical hue/chroma/luminance space rather
// than alpha compositing of two RGBA layers.
float3 toHCL(float3 c) {
    float mx=max(c.r,max(c.g,c.b));
    float mn=min(c.r,min(c.g,c.b));
    float d=mx-mn;
    float h=0.0;
    if (d>0.000001) {
        if (mx==c.r) h=(c.g-c.b)/d;
        else if (mx==c.g) h=2.0+(c.b-c.r)/d;
        else h=4.0+(c.r-c.g)/d;
        h=fract(h/6.0+1.0);
    }
    return float3(h,d,mn);
}
float3 fromHCL(float3 c) {
    float h=fract(c.x)*6.0;
    float chroma=max(0.0,c.y);
    float x=chroma*(1.0-abs(fmod(h,2.0)-1.0));
    float3 rgb;
    if (h<1.0) rgb=float3(chroma,x,0.0);
    else if (h<2.0) rgb=float3(x,chroma,0.0);
    else if (h<3.0) rgb=float3(0.0,chroma,x);
    else if (h<4.0) rgb=float3(0.0,x,chroma);
    else if (h<5.0) rgb=float3(x,0.0,chroma);
    else rgb=float3(chroma,0.0,x);
    return rgb+c.z;
}
float3 organicTransition(float2 p, float2 fireP, float t, float scale,
                         float turb, int fromMode, int toMode,
                         float aspect, float progress) {
    float u=clamp(progress,0.0,1.0);
    if (fromMode==toMode || u<=0.0)
        return effectColor(fromMode==8?fireP:p,t,scale,turb,fromMode,aspect);
    if (u>=1.0)
        return effectColor(toMode==8?fireP:p,t,scale,turb,toMode,aspect);
    float k=u*u*(3.0-2.0*u);
    float3 src=effectColor(fromMode==8?fireP:p,t,scale,turb,fromMode,aspect);
    float3 dst=effectColor(toMode==8?fireP:p,t,scale,turb,toMode,aspect);
    float3 a=toHCL(src), b=toHCL(dst);
    // At grayscale pixels hue is undefined; use the chromatic endpoint hue.
    if (a.y<0.000001) a.x=b.x;
    if (b.y<0.000001) b.x=a.x;
    float delta=fract(b.x-a.x+1.5)-0.5;
    float3 hcl=float3(fract(a.x+delta*k),mix(a.y,b.y,k),mix(a.z,b.z,k));
    return clamp(fromHCL(hcl),0.0,1.0);
}

float2 cameraWarp(float2 p,float t,float s,float turb,int mode) {
    float2 q=p*max(s,0.1);
    float r=max(length(q),0.0001);
    float a=atan2(q.y,q.x);
    if(mode==0) {
        float2 w=float2(fbm(q+float2(t*0.12,4.1)),fbm(q+float2(9.2,-t*0.14)));
        return p+(w-0.5)*turb*0.55;
    }
    if(mode==1) return rot(p,turb*2.5*sin(r*2.0-t*0.3)/(0.5+r)+t*0.12);
    if(mode==2) return p+float2(sin(q.y*3+t),sin(q.x*4-t*.7))*turb*.22;
    if(mode==3) {
        float2 z=rot(q,t*.11);
        return p+float2(sin(z.x*4-z.y*3),sin(z.y*5+z.x*3))*turb*.13;
    }
    if(mode==4) return float2(a/3.14159265, 0.7/(r+.18)-t*.22);
    if(mode==5) {
        float sector=6.2831853/8.0;
        float theta=abs(fmod(a+t*.12+sector*20.0,sector)-sector*.5);
        return float2(cos(theta),sin(theta))*length(p);
    }
    if(mode==6) return p+float2(sin(q.x*4+t+sin(q.y*5-t)),cos(q.y*5-t+sin(q.x*3+t)))*turb*.18;
    if(mode==7) return rot(p,t*.25+turb*2.3/(r+.3));
    float2 flow=q*1.5+float2(0,-t*.48);
    float2 w=float2(flameFbm(flow*1.4+float2(0,t*.11)),flameFbm(flow*1.4+float2(19.3,-t*.14)));
    return p+(w-.5)*turb*.65;
}
float3 sampleCamera(texture2d<float> source,float2 uv,constant Params &u) {
    constexpr sampler smp(coord::normalized,address::mirrored_repeat,filter::linear);
    float ca=float(source.get_width())/float(max(1u,source.get_height()));
    float2 crop=float2(min(1.0,u.aspect/ca),min(1.0,ca/u.aspect));
    uv=(uv-.5)*crop+.5;
    if(u.sourceMirror>.5) uv.x=1-uv.x;
    return source.sample(smp,float2(uv.x,1-uv.y)).rgb;
}
float3 sourceColor(texture2d<float> source,float2 p,float2 fireP,float t,constant Params &u) {
    if(u.sourceMode<.5)
        return organicTransition(p,fireP,t,u.scale,u.turbulence,u.mode,u.nextMode,u.aspect,u.blend);
    if(abs(u.sourceMode-3.0)<0.25) {
        constexpr sampler smp(coord::normalized,address::clamp_to_edge,filter::linear);
        float2 uv=fireP/float2(u.aspect,1)*.5+.5;
        return source.sample(smp,float2(uv.x,1-uv.y)).rgb;
    }
    float2 proceduralP=p;
    if((u.sourceMode>1.5 && u.sourceMode<2.5) || u.sourceMode>4.5) {
        float2 a=cameraWarp(p,t,u.scale,u.turbulence,u.mode);
        float2 b=cameraWarp(p,t,u.scale,u.turbulence,u.nextMode);
        float k=smoothstep(0.0,1.0,clamp(u.blend,0.0,1.0));
        p=mix(p,mix(a,b,k),u.sourceStrength);
    }
    float3 video=sampleCamera(source,p/float2(u.aspect,1)*.5+.5,u);
    float amount=clamp(u.sourceMix,0.0,1.0);
    if(u.sourceMode<3.5 && amount>=0.9999) return video;
    float3 procedural=organicTransition(proceduralP,fireP,t,u.scale,u.turbulence,u.mode,u.nextMode,u.aspect,u.blend);
    if(u.sourceMode>3.5) {
        // Screen composite the full procedural shader on top of the footage.
        float3 overlay=1.0-(1.0-clamp(video,0.0,1.0))*(1.0-clamp(procedural,0.0,1.0));
        return mix(video,overlay,amount);
    }
    return mix(procedural,video,amount);
}

struct LiquidSettings { float enabled, gravityX, gravityY, density, size, viscosity, trail, refraction, glow, count; };
// Each float4: xy position in UV, z radius, w mass. Second array: xy last trail position, z intensity, w unused.
struct LiquidData { float4 drops[32]; float4 trails[32]; };
float liquidDisc(float2 uv,float2 center,float radius,float aspect) {
    float2 delta=(uv-center)*float2(aspect,1.0);
    return 1.0-smoothstep(radius*0.58,radius,length(delta));
}
fragment float4 fragmentMain(VertexOut in [[stage_in]],constant Params &u [[buffer(0)]],
                             constant LiquidSettings &liq [[buffer(1)]],
                             constant LiquidData &drops [[buffer(2)]], texture2d<float> source [[texture(0)]]) {
    float2 screenUV=in.uv;
    float2 sampledUV=in.uv;
    float reactive=clamp(u.audioReactive,0.0,1.0);
    float volume=clamp(u.audioVolume,0.0,1.0);
    float bass=clamp(u.audioBass,0.0,1.0);
    float mid=clamp(u.audioMid,0.0,1.0);
    float treble=clamp(u.audioTreble,0.0,1.0);
    // Halftone is a fixed screen-space sampling lattice: every cell samples the
    // underlying shader once, at its own centre, and retains that colour/value.
    // Audio can modulate the mark coverage, never the grid coordinates or pitch.
    float halftonePitch=max(2.0,u.halftoneSize);
    float2 halftoneCell=float2(0.0);
    float2 halftoneLocal=float2(0.0);
    bool halftoneOn=u.halftoneEnabled>0.5;
    if (halftoneOn) {
        float2 gridPosition=screenUV*float2(u.aspect*720.0,720.0)/halftonePitch;
        float row=floor(gridPosition.y);
        float offset=(u.halftoneGrid>0.5) ? 0.5*fmod(row,2.0) : 0.0;
        halftoneCell=float2(floor(gridPosition.x-offset),row);
        halftoneLocal=float2(fract(gridPosition.x-offset),fract(gridPosition.y))-0.5;
        sampledUV=float2(halftoneCell.x+0.5+offset,halftoneCell.y+0.5)
                 *halftonePitch/float2(u.aspect*720.0,720.0);
    } else if (u.pixelation>1.01) {
        // Pixelation=1 is a true bypass, including when audio reactivity is on.
        // Keep the existing audio-driven pitch for deliberately pixelated scenes.
        float pix=u.pixelation*(1.0+reactive*bass*3.0);
        float2 grid=max(float2(1.0),float2(u.aspect*720.0,720.0)/pix);
        sampledUV=(floor(in.uv*grid)+0.5)/grid;
    }
    float2 p=(sampledUV-0.5)*2; p.x*=u.aspect;
    float t=u.time*u.speed;
    float2 mouse=(float2(u.mouseX,u.mouseY)-0.5)*2.0;
    mouse.x*=u.aspect;
    float2 delta=p-mouse;
    float influence=exp(-dot(delta,delta)*2.2)*u.mouseActive*u.pointerEnabled;
    float strength=(0.9+1.6*u.mouseDown)*influence;
    p=mouse+rot(delta,strength*(2.0+0.5*sin(t*1.7)));
    p+=float2(-delta.y,delta.x)*strength*0.12;
    // Fire uses the exact unwarped coordinate space of flame.zsh.
    // Other effects retain interactive mouse distortion.
    float2 originalP=(sampledUV-0.5)*2.0; originalP.x*=u.aspect;
    float3 result=sourceColor(source,p,originalP,t,u);
    if (liq.enabled > 0.5 && abs(u.sourceMode-3.0)>0.25) {
        float2 uv=sampledUV;
        float2 displacement=float2(0.0);
        float coverage=0.0;
        float trailCoverage=0.0;
        for (int i=0;i<32;i++) {
            if (float(i)>=liq.count) break;
            float4 d=drops.drops[i];
            float4 tr=drops.trails[i];
            if (d.z<=0.0) continue;
            float2 diff=(uv-d.xy)*float2(u.aspect,1.0);
            float r=max(d.z,0.001);
            float dist=length(diff);
            float surface=1.0-smoothstep(r*0.58,r,dist);
            float rim=exp(-pow((dist-r*0.78)/(r*0.17+0.0001),2.0));
            coverage=max(coverage,surface);
            displacement += (diff/(dist+0.001))*rim*r*0.30*liq.refraction;
            float2 a=tr.xy,b=d.xy;
            float2 line=(b-a)*float2(u.aspect,1.0);
            float2 rel=(uv-a)*float2(u.aspect,1.0);
            float h=clamp(dot(rel,line)/max(dot(line,line),0.000001),0.0,1.0);
            float distanceToTrail=length(rel-line*h);
            float trailMask=(1.0-smoothstep(r*0.13,r*0.34,distanceToTrail))*tr.z;
            trailCoverage=max(trailCoverage,trailMask);
            displacement += (rel-line*h)*trailMask*liq.refraction*0.14;
        }
        // Sample the underlying procedural effect at displaced coordinates.
        float2 warpedUV=uv+clamp(displacement,float2(-0.15),float2(0.15));
        float2 warpedP=(warpedUV-0.5)*2.0;
        warpedP.x*=u.aspect;
        float3 refracted=sourceColor(source,warpedP,warpedP,t,u);
        float glassMask=clamp(coverage+trailCoverage*0.55,0.0,1.0);
        result=mix(result,refracted,glassMask*0.92);
        result+=float3(0.25,0.45,0.65)*coverage*0.12*liq.refraction;
        result+=mix(float3(0.3,0.6,1.0),result,float(0.65))*trailCoverage*liq.glow*0.75;
        result=clamp(result,0.0,1.0);
    }
    // Global colour controls, applied identically to all effect modes.
    if(abs(u.sourceMode-3.0)>0.25) {
    float exposure=u.exposure+reactive*volume*0.65;
    result*=exp2(exposure);
    float luma=dot(result,float3(0.2126,0.7152,0.0722));
    result=mix(float3(luma),result,max(0.0,u.saturation)*(1.0+reactive*mid*0.5));
    float angle=u.hue*6.2831853+reactive*treble*0.3;
    float3 axis=float3(0.577350269);
    result=result*cos(angle)+cross(axis,result)*sin(angle)+axis*dot(axis,result)*(1.0-cos(angle));
    result=(result-0.5)*max(0.0,u.contrast)+0.5;
    float low=min(u.colorLow,u.colorHigh-0.001);
    result=clamp((result-low)/max(0.001,u.colorHigh-low),0.0,1.0);
    if (u.threshold>0.001) {
        float intensity=dot(result,float3(0.2126,0.7152,0.0722));
        float cutoff=0.5+reactive*bass*0.15;
        float bw=smoothstep(cutoff-0.06,cutoff+0.06,intensity);
        result=mix(result,float3(bw),clamp(u.threshold,0.0,1.0));
    }
    // Procedural edge enhancement (local analytic sample of image luminance).
    // A compact contrast-preserving unsharp operator using the field's colour gradient.
    if (u.sharpness>0.001) {
        float local=dot(result,float3(0.2126,0.7152,0.0722));
        float edge=length(float2(dfdx(local),dfdy(local)));
        result=clamp(result+(result-float3(local))*edge*u.sharpness*2.0,0.0,1.0);
    }
    }
    if (halftoneOn) {
        float2 f=halftoneLocal;
        float2 af=abs(f);
        // Cell colour comes from the original procedural shader evaluated at
        // the cell centre, including the user's global colour adjustments.
        float3 cellColor=clamp(result,0.0,1.0);
        float cellLuma=dot(cellColor,float3(0.2126,0.7152,0.0722));
        // Bright cells produce larger luminous marks on a black background.
        // The lattice is invariant under audio, time, and changes in luminance.
        float ink=clamp(cellLuma*u.halftoneGain*(1.0+reactive*mid*0.45),0.0,1.0);
        float radius=sqrt(ink)*0.48;
        int shape=int(u.halftoneShape+0.5);
        float d=length(f);
        if (shape==1) d=max(af.x,af.y)*1.15;
        else if (shape==2) d=(af.x+af.y)*0.9;
        else if (shape==3) {
            // Equilateral triangular distance field, fixed within each cell.
            float2 q=f;
            q.x=abs(q.x);
            d=max(q.y*0.95+q.x*0.58,-q.y*1.16);
        }
        else if (shape==4) d=min(max(af.x*3.0,af.y),max(af.y*3.0,af.x));
        else if (shape==5) d=min(max(af.x*4.0,af.y),max(af.y*4.0,af.x));
        else if (shape==6) {float a=atan2(f.y,f.x);d=length(f)/(0.65+0.35*cos(5.0*a));}
        float mark;
        if (shape>=7) {
            // Actual bitmap glyphs: space, period, colon, dash, plus, asterisk,
            // hash, at sign, dense block. Select by sampled luminance, never cell hash.
            const uint glyphRows[63] = {0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 4u, 4u, 0u, 4u, 4u, 0u, 4u, 4u, 0u, 0u, 0u, 0u, 31u, 0u, 0u, 0u, 0u, 4u, 4u, 31u, 4u, 4u, 0u, 0u, 21u, 14u, 31u, 14u, 21u, 0u, 10u, 10u, 31u, 10u, 31u, 10u, 10u, 14u, 17u, 23u, 23u, 23u, 16u, 15u, 31u, 27u, 31u, 21u, 31u, 27u, 31u};
            int glyph=min(8,int(floor(ink*8.0+0.5)));
            float2 g=(f+0.5)*float2(7.0,9.0)-1.0;
            int gx=int(floor(g.x));
            int gy=int(floor(g.y));
            mark=0.0;
            if (gx>=0 && gx<5 && gy>=0 && gy<7) {
                uint bits=glyphRows[glyph*7+gy];
                mark=float((bits >> uint(4-gx)) & 1u);
            }
        } else {
            float aa=max(fwidth(d),0.004);
            mark=(ink>0.0001) ? 1.0-smoothstep(radius-aa,radius+aa,d) : 0.0;
        }
        // Fixed black background preserves the luminous image polarity.
        result=cellColor*mark;
    }
    result=clamp(result,0.0,1.0);
    if (u.fadeSeconds > 0.0001) {
        float f=smoothstep(0.0,1.0,clamp(u.time/u.fadeSeconds,0.0,1.0));
        result=mix(float3(u.fadeRed,u.fadeGreen,u.fadeBlue),result,f);
    }
    return float4(result,1);
}
// QBRiQ 3D geometry, ported from app/metal_shader.txt (v0.2.112).
struct GeoOut { float4 position [[position]]; float3 color; float pointSize [[point_size]]; };
float geoHeight(float3 c,float2 uv,constant float *a){
 int source=int(a[41]); float d=dot(c,float3(.2126,.7152,.0722));
 if(source>=1&&source<=3)d=c[source-1];
 if(source==4)d=noise2(uv*12+a[2]*.4);
 if(source==5)d=.5+.5*sin(uv.x*18+a[2]*3)*clamp(a[13],0.0,1.0);
 if(a[51]>.5)d=1-d;
 return (d-.5)*a[43]*.01*(1+a[50]*.01*a[13]);
}
float3 geoRotate(float3 p,constant float *a){
 float k=.01745329252; p.yz=rot(p.yz,a[45]*k); p.xz=rot(p.xz,(a[46]+a[48]*a[2])*k); p.xy=rot(p.xy,a[47]*k); return p;
}
vertex GeoOut geoVertex(uint vid [[vertex_id]],uint iid [[instance_id]],texture2d<float> src [[texture(0)]],constant float *a [[buffer(2)]]){
 uint w=uint(a[0]),h=uint(a[1]),nx=uint(a[42]),ny=min(512u,max(2u,uint(round(a[42]*a[1]/a[0])))); int mode=int(a[40]);
 bool surface=mode==3||mode==6; uint stride=surface?nx-1:nx;
 float2 cell=float2(iid%stride,iid/stride), grid=float2(nx,ny), uv=(cell+.5)/grid;
 float2 corners[6]={float2(0,0),float2(1,0),float2(0,1),float2(0,1),float2(1,0),float2(1,1)};
 if(surface){uv=(cell+corners[vid]*float2(1,mode==6?.32:1)+.5)/grid;}
 constexpr sampler smp(coord::normalized,address::clamp_to_edge,filter::linear);
 float3 color=src.sample(smp,uv,level(0)).rgb;
 float depth=geoHeight(color,uv,a); float aspect=a[0]/a[1];
 float3 p=float3((uv.x-.5)*2*aspect,(.5-uv.y)*2,depth);
 if(mode==2||mode==4){
   uint face=vid/6; float2 q=corners[vid%6]-.5; float3 v;
   if(face==0)v=float3(q,.5);else if(face==1)v=float3(q,-.5);else if(face==2)v=float3(.5,q);else if(face==3)v=float3(-.5,q);else if(face==4)v=float3(q.x,.5,q.y);else v=float3(q.x,-.5,q.y);
   float sz=2*aspect/float(nx)*a[44]*.01;
   if(mode==4){float bottom=-a[43]*.005;float top=max(bottom+sz*.1,depth);p.z=(top+bottom)*.5;v.z*=max(sz*.1,top-bottom)/sz;}
   p+=v*sz; color*=face==0?1.0:face==1?.48:face==2?.8:face==3?.6:face==4?.9:.55;
 }
 p=geoRotate(p,a); float camera= max(.2,5-p.z); float zoom=a[49]*.01;
 GeoOut o; o.position=float4(p.x*zoom*3/aspect,p.y*zoom*3,clamp(camera/10,0.0,1.0)*camera,camera);o.color=color;
 o.pointSize=clamp(a[0]/float(nx)*a[44]*.01*3/camera*zoom,1.0,256.0);return o;
}
fragment float4 geoSolid(GeoOut in [[stage_in]]){return float4(in.color,1);}
fragment float4 geoPoint(GeoOut in [[stage_in]],float2 uv [[point_coord]],constant float *a [[buffer(2)]]){
 float2 q=uv*2-1;float r=dot(q,q);if(r>1)discard_fragment();float shade=1;
 if(int(a[40])==5)shade=.35+.65*max(0.0,dot(float3(q.x,-q.y,sqrt(max(0.0,1-r))),normalize(float3(-.4,.6,1))));
 return float4(in.color*shade,1);
}

// QBRiQ v0.2.112 postFX: texture-sampling adaptation of the original 14
// image-space operators. A render pass per enabled effect preserves the original
// fixed stack order; no intermediate texture ever travels through the CPU.
float3 postSample(texture2d<float> tex,float2 q) {
    constexpr sampler smp(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 size=float2(tex.get_width(),tex.get_height());
    float2 edge=max(size-1.0,float2(1.0));
    q=edge*(1.0-abs(fract(q/(2.0*edge))*2.0-1.0));
    q=clamp(q,float2(0),size-1.0);
    return tex.sample(smp,(q+0.5)/size).rgb;
}
fragment float4 livePostFX(VertexOut in [[stage_in]],
                           texture2d<float> src [[texture(0)]],
                           texture2d<float> history [[texture(1)]],
                           constant float4 &fx [[buffer(0)]],
                           constant float4 &fade [[buffer(1)]]) {
    float2 sz=float2(src.get_width(),src.get_height());
    float2 p=in.position.xy-0.5;
    float2 q=(p-sz*0.5)/sz.y;
    float h=sz.y;
    int mode=int(fx.x+0.5);
    float k=clamp(fx.y,0.0,1.0),t=fx.z;
    float3 c=postSample(src,p),v=c;
    float l=dot(c,float3(.2126,.7152,.0722));
    if(mode==0){float2 d=q*h*.12*k;v=float3(postSample(src,p+d).r,c.g,postSample(src,p-d).b);}
    if(mode==1){v=postSample(src,p+q*dot(q,q)*h*k*2);}
    if(mode==2){float2 cell=floor(p/max(4.0,60*k));float2 d=float2(hash2(cell),hash2(cell+float2(17.0)))-.5;v=postSample(src,p+d*h*.18*k);}
    if(mode==3){float3 glow=float3(0);for(int j=0;j<8;j++){float ang=float(j)*.785398;float3 s=postSample(src,p+float2(cos(ang),sin(ang))*h*.025*k);glow+=max(s-.55,float3(0));}v=c+glow*.35*k*float3(1.2,.8,.65);}
    if(mode==4)v=mix(c,.5+.5*cos(6.283185*(l*2+t*.2+float3(0,.33,.67))),k);
    if(mode==5){float3 d=postSample(src,p+float2(2,2))-postSample(src,p-float2(2,2));v=mix(c,clamp(.5+d*3,float3(0),float3(1)),k);}
    if(mode==6)v=mix(c,select(c,1-c,c>.5),k);
    if(mode==7)v=mix(c,.5+.5*cos(l*25+float3(0,.5,1.0)+t),k);
    if(mode==8)v=mix(c,float3(smoothstep(.08,.22,abs(fract(l*12)-.5))),k);
    if(mode==9){float levels=max(2.0,round(24-22*k));v=round(c*(levels-1))/(levels-1);}
    float2 hs=float2(history.get_width(),history.get_height());
    float2 hp=all(hs==sz) ? p : (p+0.5)*hs/sz-0.5;
    float2 zoomp=sz*.5+(p-sz*.5)*.97;
    float2 hz=all(hs==sz) ? zoomp : (zoomp+0.5)*hs/sz-0.5;
    if(mode==10)v=mix(c,postSample(history,hp),k*step(fract(t*.6+p.y/h),.55));
    if(mode==11)v=mix(c,postSample(history,hz),k*.92);
    if(mode==12){float3 best=c;for(int j=1;j<=16;j++){float3 s=postSample(src,p-float2(float(j)*k*3,0));if(dot(s,float3(.2126,.7152,.0722))>dot(best,float3(.2126,.7152,.0722)))best=s;}v=mix(c,best,k);}
    if(mode==13)v=mix(c,postSample(history,hp),k*.9);
    // Mode 14 is the final identity/display pass; optional export fade is last.
    return float4(mix(fade.rgb,clamp(v,0.0,1.0),fade.a),1);
}

"""#

final class InteractiveView: MTKView {
    var pointer = SIMD2<Float>(0.5,0.5)
    var pointerActive: Float = 0
    var pressed: Float = 0
    private var tracking: NSTrackingArea?
    // NSView bounds are in points, not physical backing pixels. In particular,
    // a Retina window and an external non-Retina window need different sizes.
    // Explicitly follow the backing conversion so AppKit never stretches a
    // point-sized drawable, including when dragging between displays.
    private func syncDrawableToBacking() {
        guard window != nil else {return}
        let pixels=convertToBacking(bounds).size
        guard pixels.width.isFinite,pixels.height.isFinite,pixels.width>=1,pixels.height>=1 else {return}
        let target=CGSize(width:pixels.width.rounded(),height:pixels.height.rounded())
        if drawableSize != target {drawableSize=target}
    }
    override func setFrameSize(_ newSize:NSSize) {
        super.setFrameSize(newSize)
        syncDrawableToBacking()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncDrawableToBacking()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncDrawableToBacking()
    }
    override func layout() {
        super.layout()
        syncDrawableToBacking()
    }
    override func updateTrackingAreas() {
        if let tracking = tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(tracking!)
        super.updateTrackingAreas()
    }
    private func updatePointer(_ event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        pointer = SIMD2<Float>(Float(min(max(location.x / max(bounds.width,1),0),1)), Float(min(max(location.y / max(bounds.height,1),0),1)))
        pointerActive = 1
    }
    override func mouseMoved(with event: NSEvent) { updatePointer(event) }
    override func mouseDragged(with event: NSEvent) { updatePointer(event) }
    override func rightMouseDragged(with event: NSEvent) { updatePointer(event) }
    override func mouseEntered(with event: NSEvent) { updatePointer(event) }
    override func mouseExited(with event: NSEvent) { pointerActive = 0 }
    override func mouseDown(with event: NSEvent) { pressed = 1; updatePointer(event) }
    override func mouseUp(with event: NSEvent) { pressed = 0; updatePointer(event) }
    override func rightMouseDown(with event: NSEvent) { pressed = 1; updatePointer(event) }
    override func rightMouseUp(with event: NSEvent) { pressed = 0; updatePointer(event) }
}

struct GeometrySettings: Codable {
    var mode: Int = 0
    var depthSource: Int = 0
    var values: [Float] = [64,100,80,25,-25,0,15,100,50]
    var invert: Bool = false
    var background: [Float] = [0.063,0.067,0.082]
}
struct CameraSettings: Codable {
    var distorted: Bool = true
    var strength: Float = 1
    var mirrored: Bool = true
    var overlay: Bool? = nil
    var mix: Float? = nil
    var mode:Float {overlay == true ? (distorted ? 5 : 4) : (distorted ? 2 : 1)}
}
// Intensity slots retain their original QBRiQ indices.
let postFXNames=["Chromatic aberration","Lens distortion","Prismatic refraction","Bloom & halation",
                 "Colorama","Emboss","Solarisation","Liquid chrome","Contour mapping","Posterisation",
                 "Slit scan","Recursive feedback","Pixel sorting","Temporal echo"]
struct PostFXSettings: Codable {
    var enabled:Bool=true
    var amounts:[Float]=Array(repeating:0,count:14)
    var remembered:[Float]?=nil
    var activeEffects:[(Int,Float)] {
        if !enabled {return []}
        return amounts.prefix(14).enumerated().compactMap { i,v in
            guard v.isFinite && v>0.0001 else {return nil}
            return (i,min(1,v))
        }
    }
    var usesHistory:Bool {activeEffects.contains(where:{$0.0==10 || $0.0==11 || $0.0==13})}
}
struct VisualSettings: Codable {
    var postValues: [Float]
    var shape: Int
    var offsetGrid: Bool
    var pointer: Bool
    var liquidValues: [Float]
    var liquidEnabled: Bool
    var transitionSeconds: Double
    var geometry: GeometrySettings? = nil
    var camera: CameraSettings? = nil
    var halftoneEnabled: Bool? = nil
    var halftoneGain: Float? = nil
    var postFX: PostFXSettings? = nil
}

struct Preset: Codable {
    var name: String
    var mode: Int32
    var speed: Float
    var turbulence: Float
    var scale: Float
    var visual: VisualSettings? = nil
}

// MARK: - Audio-clock automation project (versioned, editable JSON)
struct AutomationLane {
    let key:String
    let name:String
    let group:String
    let lo:Float
    let hi:Float
    let initial:Float
    let discrete:Bool
    init(_ key:String,_ name:String,_ group:String,_ lo:Float,_ hi:Float,_ initial:Float,_ discrete:Bool=false) {
        self.key=key;self.name=name;self.group=group;self.lo=lo;self.hi=hi;self.initial=initial;self.discrete=discrete
    }
    func clamp(_ x:Float)->Float {
        let v=x.isFinite ? min(hi,max(lo,x)) : initial
        return discrete ? v.rounded() : v
    }
}
let automationLanes:[AutomationLane] = {
    var a:[AutomationLane]=[
        AutomationLane("mode","Shader","Motion",0,8,8,true),
        AutomationLane("speed","Speed","Motion",0,4,0.1),
        AutomationLane("turbulence","Turbulence","Motion",0,4,1.4),
        AutomationLane("scale","Scale","Motion",0.1,4,1.2),
        AutomationLane("transition","Morph time","Motion",0,10,2),
        AutomationLane("pointer","Pointer enabled","Motion",0,1,1,true),
        AutomationLane("pointerX","Pointer X","Motion",0,1,0.5),
        AutomationLane("pointerY","Pointer Y","Motion",0,1,0.5),
        AutomationLane("pointerDown","Pointer pressed","Motion",0,1,0,true),
        AutomationLane("pointerActive","Pointer active","Motion",0,1,0,true),
        AutomationLane("exposure","Exposure","Colour",-3,3,0),
        AutomationLane("saturation","Saturation","Colour",0,3,1),
        AutomationLane("hue","Hue","Colour",-1,1,0),
        AutomationLane("contrast","Contrast","Colour",0,3,1),
        AutomationLane("threshold","Threshold","Colour",0,1,0),
        AutomationLane("sharpness","Sharpness","Colour",0,4,0),
        AutomationLane("pixelation","Pixelation","Colour",1,80,1),
        AutomationLane("low","Colour low","Colour",0,0.99,0),
        AutomationLane("high","Colour high","Colour",0.01,1,1),
        AutomationLane("reactivity","Audio reactivity","Colour",0,1,0),
        AutomationLane("halftone","Halftone on","Halftone",0,1,0,true),
        AutomationLane("pitch","Cell pitch","Halftone",2,80,12),
        AutomationLane("ink","Ink gain","Halftone",0,2,1),
        AutomationLane("shape","Cell shape","Halftone",0,7,0,true),
        AutomationLane("grid","Offset grid","Halftone",0,1,0,true),
        AutomationLane("geometry","Geometry type","3D",0,6,0,true),
        AutomationLane("depthSource","Depth source","3D",0,5,0,true),
        AutomationLane("invert","Invert depth","3D",0,1,0,true),
        AutomationLane("bgR","Background red","3D",0,1,0.063),
        AutomationLane("bgG","Background green","3D",0,1,0.067),
        AutomationLane("bgB","Background blue","3D",0,1,0.082),
        AutomationLane("liquid","Droplets on","Liquid",0,1,0,true),
        AutomationLane("rack","FX rack on","Post FX",0,1,1,true),
        AutomationLane("sourceKind","Visual source (0 shader / 1 file / 2 camera)","Video",0,2,0,true),
        AutomationLane("sourceWarp","Video warp","Video",0,1,1,true),
        AutomationLane("sourceOverlay","Shader overlay","Video",0,1,0,true),
        AutomationLane("sourceStrength","Warp amount","Video",0,3,1),
        AutomationLane("sourceMirror","Mirror video","Video",0,1,1,true),
        AutomationLane("sourceMix","Visual blend","Video",0,1,1),
        AutomationLane("sourceLoop","Loop video file","Video",0,1,1,true)
    ]
    let geo:[(String,Float,Float,Float)]=[("Grid density",8,200,64),("Depth",0,400,100),("Object size",5,200,80),("Rotation X",-180,180,25),("Rotation Y",-180,180,-25),("Rotation Z",-180,180,0),("Orbit rate",-120,120,15),("Zoom",10,300,100),("Audio depth",0,200,50)]
    for (i,s) in geo.enumerated() {a.append(AutomationLane("geo"+String(i),s.0,"3D",s.1,s.2,s.3))}
    let liquidNames=["Gravity X","Gravity Y","Density","Drop size","Viscosity","Trail","Refraction","Glow"]
    let initial:[Float]=[0,-1,0.5,0.5,0.4,0.7,0.8,0.25]
    for (i,n) in liquidNames.enumerated() {a.append(AutomationLane("liq"+String(i),n,"Liquid",i<2 ? -2 : 0,i<2 ? 2 : 1,initial[i]))}
    for (i,n) in postFXNames.enumerated() {a.append(AutomationLane("fx"+String(i),n,"Post FX",0,1,0))}
    return a
}()
let automationByKey=Dictionary(uniqueKeysWithValues:automationLanes.map {($0.key,$0)})
let automationPostKeys=["exposure","saturation","hue","contrast","threshold","sharpness","pixelation","pitch","low","high","reactivity"]
struct AutomationPoint:Codable {
    var id:UUID=UUID()
    var time:Double
    var value:Float
    // A ramp belongs to its destination keyframe. First touches and switches are holds.
    var ramp:Bool=false
}
struct AutomationFrame {
    var params:Params
    var liquid:LiquidSettings
    var geometry:GeometrySettings
    var fx:PostFXSettings
    var visualSample:VisualSample? = nil
    var visualKind:Int = 0
    var previewLiveCamera:Bool = false
}
struct AutomationProject:Codable {
    var format:Int=1
    var id:UUID=UUID()
    var name:String
    var audioPath:String?
    var duration:Double
    var baseline:[String:Float]
    var tracks:[String:[AutomationPoint]]=[:]
    // Optional fields decode old version-1 project JSON without migration.
    var visualFilePath:String? = nil
    var cameraTakes:[CameraTake]? = nil

    func visualSample(at time:Double,kind:Int,loop:Bool)->VisualSample? {
        if kind==1,let path=visualFilePath {
            return VisualSample(url:URL(fileURLWithPath:path),time:time,loop:loop)
        }
        if kind==2,let take=cameraTakes?.last(where:{$0.contains(time)}) {
            return VisualSample(url:URL(fileURLWithPath:take.path),time:time-take.start,loop:false)
        }
        return nil
    }

    static func upperBound(_ points:[AutomationPoint],_ time:Double)->Int {
        var l=0,r=points.count
        while l<r {
            let m=(l+r)/2
            if points[m].time<=time {l=m+1} else {r=m}
        }
        return l
    }
    func value(_ key:String,at time:Double)->Float {
        let initial=baseline[key] ?? automationByKey[key]?.initial ?? 0
        guard let points=tracks[key],!points.isEmpty else {return initial}
        let i=Self.upperBound(points,time)
        guard i>0 else {return initial}
        let a=points[i-1]
        if i<points.count,points[i].ramp,automationByKey[key]?.discrete==false {
            let b=points[i]
            let f=Float(min(1,max(0,(time-a.time)/max(0.000001,b.time-a.time))))
            return a.value+(b.value-a.value)*f
        }
        return a.value
    }
    func values(at time:Double)->[String:Float] {
        Dictionary(uniqueKeysWithValues:automationLanes.map {($0.key,value($0.key,at:time))})
    }
    func frame(at time:Double,values:[String:Float]?=nil)->AutomationFrame {
        let v=values ?? self.values(at:time)
        func get(_ k:String)->Float {v[k] ?? automationByKey[k]?.initial ?? 0}
        var a=Int32(get("mode")),b=a
        var blend:Float=0
        if let events=tracks["mode"],!events.isEmpty {
            let i=Self.upperBound(events,time)
            if i>0 {
                let e=events[i-1]
                b=Int32(e.value)
                a=i>1 ? Int32(events[i-2].value) : Int32(baseline["mode"] ?? 8)
                let length=Double(value("transition",at:e.time))
                let f=length>0 ? Float(min(1,max(0,(time-e.time)/length))) : 1
                if f>=1 {a=b} else {blend=f*f*(3-2*f)}
            }
        }
        var p=Params(time:Float(time),speed:get("speed"),turbulence:get("turbulence"),scale:get("scale"),aspect:1,
                     mode:a,mouseX:get("pointerX"),mouseY:get("pointerY"),mouseDown:get("pointerDown"),mouseActive:get("pointerActive"),nextMode:b,blend:a==b ? 0 : blend,
                     fadeSeconds:0,fadeRed:0,fadeGreen:0,fadeBlue:0)
        p.exposure=get("exposure");p.saturation=get("saturation");p.hue=get("hue");p.contrast=get("contrast")
        p.threshold=get("threshold");p.sharpness=get("sharpness");p.pixelation=get("pixelation")
        p.halftoneEnabled=get("halftone");p.halftoneSize=get("pitch");p.halftoneGain=get("ink")
        p.halftoneShape=get("shape");p.halftoneGrid=get("grid")
        p.colorLow=get("low");p.colorHigh=get("high");p.audioReactive=get("reactivity");p.pointerEnabled=get("pointer")
        var l=LiquidSettings()
        l.enabled=get("liquid");l.gravityX=get("liq0");l.gravityY=get("liq1");l.density=get("liq2")
        l.size=get("liq3");l.viscosity=get("liq4");l.trail=get("liq5");l.refraction=get("liq6");l.glow=get("liq7")
        let g=GeometrySettings(mode:Int(get("geometry")),depthSource:Int(get("depthSource")),values:(0..<9).map{get("geo"+String($0))},invert:get("invert")>0.5,background:[get("bgR"),get("bgG"),get("bgB")])
        let fx=PostFXSettings(enabled:get("rack")>0.5,amounts:(0..<14).map{get("fx"+String($0))})
        let kind=Int(get("sourceKind"))
        let warp=get("sourceWarp")>0.5,overlay=get("sourceOverlay")>0.5
        p.sourceMode=kind==0 ? 0 : (overlay ? (warp ? 5 : 4) : (warp ? 2 : 1))
        p.sourceStrength=get("sourceStrength");p.sourceMirror=get("sourceMirror");p.sourceMix=get("sourceMix")
        return AutomationFrame(params:p,liquid:l,geometry:g,fx:fx,
                               visualSample:visualSample(at:time,kind:kind,loop:get("sourceLoop")>0.5),visualKind:kind)
    }
    @discardableResult mutating func write(_ key:String,time:Double,value:Float,ramp:Bool,id:UUID?=nil)->UUID? {
        guard let lane=automationByKey[key],time.isFinite,value.isFinite else {return nil}
        let t=min(duration,max(0,time))
        var points=tracks[key] ?? []
        if let id=id,let old=points.firstIndex(where:{$0.id==id}) {points.remove(at:old)}
        let upper=Self.upperBound(points,t)
        let near=[upper-1,upper].first{points.indices.contains($0) && abs(points[$0].time-t)<0.006}
        let point=AutomationPoint(id:id ?? near.map{points[$0].id} ?? UUID(),time:t,value:lane.clamp(value),ramp:ramp && !lane.discrete)
        if let index=near {points.remove(at:index)}
        let dest=Self.upperBound(points,t)
        points.insert(point,at:dest)
        tracks[key]=points
        return point.id
    }
    mutating func remove(_ key:String,id:UUID) {
        tracks[key]?.removeAll(where:{$0.id==id})
        if tracks[key]?.isEmpty==true {tracks.removeValue(forKey:key)}
    }
    func validated()->AutomationProject? {
        guard format==1,duration.isFinite,duration>0,duration<=3600,
              !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,name.count<=200 else {return nil}
        var result=self
        if let path=visualFilePath {guard !path.isEmpty,path.hasPrefix("/"),path.count<=8192 else {return nil}}
        if let takes=cameraTakes {
            guard takes.count<=2000 else {return nil}
            var seen=Set<UUID>()
            for take in takes {
                guard take.start.isFinite,take.duration.isFinite,take.start>=0,take.duration>0,
                      take.start<duration,take.end<=duration+0.05,take.path.hasPrefix("/"),
                      take.path.count<=8192,seen.insert(take.id).inserted else {return nil}
            }
        }
        var count=0
        result.baseline=Dictionary(uniqueKeysWithValues:automationLanes.map {($0.key,$0.clamp(baseline[$0.key] ?? $0.initial))})
        result.tracks=[:]
        for (key,points) in tracks {
            guard let lane=automationByKey[key] else {continue}
            count+=points.count
            guard count<=500000 else {return nil}
            var ids=Set<UUID>()
            var clean:[AutomationPoint]=[]
            for var p in points.sorted(by:{$0.time<$1.time}) {
                guard p.time.isFinite,p.value.isFinite,p.time>=0,p.time<=duration+0.01,ids.insert(p.id).inserted else {return nil}
                p.time=min(duration,p.time);p.value=lane.clamp(p.value);p.ramp=p.ramp && !lane.discrete
                if let last=clean.last,abs(last.time-p.time)<0.000001 {clean.removeLast()}
                clean.append(p)
            }
            if !clean.isEmpty {result.tracks[key]=clean}
        }
        return result
    }
}

struct LiquidSettings {
    var enabled: Float = 0
    var gravityX: Float = 0
    var gravityY: Float = -1
    var density: Float = 0.5
    var size: Float = 0.5
    var viscosity: Float = 0.4
    var trail: Float = 0.7
    var refraction: Float = 0.8
    var glow: Float = 0.25
    var count: Float = 0
}
struct LiquidData {
    var drops: [SIMD4<Float>] = Array(repeating: .zero, count: 32)
    var trails: [SIMD4<Float>] = Array(repeating: .zero, count: 32)
}
// Fixed-timestep deterministic droplet dynamics shared by preview and export.
final class LiquidSimulation {
    var state=LiquidData()
    var lastTime: Double=0
    private var seed: UInt32=0x91e10da5
    init() { reset() }
    private func random() -> Float {
        seed = 1664525 &* seed &+ 1013904223
        return Float(seed & 0x00ffffff)/Float(0x01000000)
    }
    func reset() {
        seed=0x91e10da5;lastTime=0;state=LiquidData()
        for i in 0..<32 {
            let x=0.04+random()*0.92
            let y=0.10+random()*0.85
            let r=0.008+random()*0.014
            state.drops[i]=SIMD4(x,y,r,r*r)
            state.trails[i]=SIMD4(x,y,0,0)
        }
    }
    func advance(to time:Double, settings:LiquidSettings) {
        let target=max(0,time)
        if target < lastTime { reset() }
        let steps=min(2400,Int((target-lastTime)*60.0))
        if steps<=0 { return }
        let count=min(32,max(0,Int(settings.count)))
        for _ in 0..<steps {
            for i in 0..<count {
                var d=state.drops[i]
                if d.z<=0 {continue}
                let radius=d.z*(0.55+settings.size)
                let adhesion=max(0.05,1.0-settings.viscosity)
                let massBoost: Float = min(4.0, max(0.3, d.w / 0.00025))
                let driftScale: Float = (1.0 / 60.0) * 0.14 * adhesion * massBoost
                let drift = SIMD2<Float>(settings.gravityX, settings.gravityY) * driftScale
                let old=SIMD2(d.x,d.y)
                let moved=old+drift
                d.x=moved.x;d.y=moved.y
                var trail=state.trails[i]
                if sqrt(pow(moved.x-trail.x,2)+pow(moved.y-trail.y,2))>radius*0.8 {
                    trail.x=old.x;trail.y=old.y;trail.z=min(1,trail.z+settings.trail*0.14)
                }
                trail.z=max(0,trail.z-0.003*(1.1-settings.trail))
                state.trails[i]=trail
                if d.x < -0.08 || d.x > 1.08 || d.y < -0.08 || d.y > 1.08 {
                    d.x=0.05+random()*0.9
                    d.y=settings.gravityY<0 ? 1.02 : 0.02
                    d.z=0.008+random()*0.014
                    d.w=d.z*d.z
                    state.trails[i]=SIMD4(d.x,d.y,0,0)
                }
                state.drops[i]=d
            }
            // Coalescence: combine masses and move the surviving droplet to their centre of mass.
            if count>1 {
                for i in 0..<(count-1) {
                    if state.drops[i].z<=0 {continue}
                    for j in (i+1)..<count {
                        if state.drops[j].z<=0 {continue}
                        let a=state.drops[i],b=state.drops[j]
                        let dx=a.x-b.x,dy=a.y-b.y
                        if dx*dx+dy*dy < pow((a.z+b.z)*0.55,2) {
                            let m=a.w+b.w
                            state.drops[i]=SIMD4((a.x*a.w+b.x*b.w)/m,(a.y*a.w+b.y*b.w)/m,sqrt(m),m)
                            state.drops[j].z=0
                        }
                    }
                }
            }
        }
        lastTime += Double(steps)/60.0
    }
}


final class AudioAnalysis {
    var bands:[(Float,Float,Float,Float)]=[]
    let step:Double=1.0/30.0
    init?(url:URL) {
        guard let file=try? AVAudioFile(forReading:url),file.processingFormat.channelCount>0 else {return nil}
        let format=file.processingFormat
        let rate=format.sampleRate
        guard rate>0 else {return nil}
        let chunk=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4096)!
        var low:Float=0,mid:Float=0
        var sum:Float=0,b:Float=0,m:Float=0,h:Float=0
        var n=0
        let samplesPerFrame=max(1,Int(rate/30.0))
        let alphaLow=Float(min(1,2*Double.pi*180/rate))
        let alphaMid=Float(min(1,2*Double.pi*2200/rate))
        while bands.count<108000 {
            do {try file.read(into:chunk)} catch {break}
            let count=Int(chunk.frameLength)
            if count==0 {break}
            guard let channels=chunk.floatChannelData else {break}
            for i in 0..<count {
                let v=channels[0][i]
                low+=(v-low)*alphaLow
                mid+=(v-mid)*alphaMid
                let bass=low, middle=mid-low, high=v-mid
                sum+=v*v;b+=bass*bass;m+=middle*middle;h+=high*high
                n+=1
                if n>=samplesPerFrame {
                    let k=1/Float(n)
                    bands.append((min(1,sqrt(sum*k)*5),min(1,sqrt(b*k)*8),min(1,sqrt(m*k)*8),min(1,sqrt(h*k)*12)))
                    sum=0;b=0;m=0;h=0;n=0
                }
            }
        }
        if bands.isEmpty {bands=[(0,0,0,0)]}
    }
    func at(_ time:Double)->(Float,Float,Float,Float) {
        let index=min(bands.count-1,max(0,Int(max(0,time)/step)))
        return bands[index]
    }
}

final class CameraFrame {
    let texture: MTLTexture
    // Retain both Core Video objects until Metal finishes reading the texture.
    let backing: CVMetalTexture?
    let pixels: CVPixelBuffer
    init(texture: MTLTexture, backing: CVMetalTexture?, pixels: CVPixelBuffer) {
        self.texture=texture; self.backing=backing; self.pixels=pixels
    }
}
final class CaptureSource: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let device: MTLDevice
    private let sessionQueue=DispatchQueue(label:"metal.capture.sessions")
    private let videoQueue=DispatchQueue(label:"metal.capture.video")
    private let audioQueue=DispatchQueue(label:"metal.capture.audio")
    private let lock=NSLock()
    private var videoSession: AVCaptureSession?
    private var audioSession: AVCaptureSession?
    private var cache: CVMetalTextureCache?
    private var latest: CameraFrame?
    private var latestStamp: Double=0
    private var audioBands: (Float,Float,Float,Float)=(0,0,0,0)
    private var audioStamp: Double=0
    private var low: Float=0
    private var mid: Float=0
    private var recordURL: URL?
    private var recordFile: AVAudioFile?
    private var recordError: String?
    private var recordFrames: AVAudioFramePosition=0
    private var recordDuration: Double=0
    init(device: MTLDevice) {
        self.device=device
        super.init()
        CVMetalTextureCacheCreate(kCFAllocatorDefault,nil,device,nil,&cache)
    }
    func frame() -> CameraFrame? {
        lock.lock(); defer {lock.unlock()}
        return ProcessInfo.processInfo.systemUptime-latestStamp<2 ? latest : nil
    }
    func bands() -> (Float,Float,Float,Float) {
        lock.lock(); defer {lock.unlock()}
        if ProcessInfo.processInfo.systemUptime-audioStamp>0.3 {return (0,0,0,0)}
        return audioBands
    }
    static func devices(_ media: AVMediaType) -> [AVCaptureDevice] {
        // Discover built-in, USB and (on supported macOS versions) Continuity cameras.
        let types: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) {
            types = media == .video
                ? [.builtInWideAngleCamera, .external, .continuityCamera]
                : [.microphone, .external]
        } else {
            types = media == .video
                ? [.builtInWideAngleCamera, .externalUnknown]
                : [.builtInMicrophone, .externalUnknown]
        }
        let discovery=AVCaptureDevice.DiscoverySession(deviceTypes:types,mediaType:media,position:.unspecified)
        var found=discovery.devices
        if let preferred=AVCaptureDevice.default(for:media) {
            found.removeAll(where:{$0.uniqueID==preferred.uniqueID})
            found.insert(preferred,at:0)
        }
        return found
    }
    func start(_ media: AVMediaType, device: AVCaptureDevice, completion: @escaping (String?) -> Void) {
        let open: (Bool) -> Void = { [weak self] allowed in
            guard let self=self else {return}
            guard allowed else {
                DispatchQueue.main.async {completion("Permission denied. Enable access in System Settings → Privacy & Security.")}
                return
            }
            self.sessionQueue.async {
                var errorMessage: String?
                do {
                    if media == .video, let old=self.videoSession {old.stopRunning();self.videoSession=nil}
                    if media == .audio, let old=self.audioSession {old.stopRunning();self.audioSession=nil}
                    let session=AVCaptureSession()
                    let input=try AVCaptureDeviceInput(device:device)
                    session.beginConfiguration()
                    guard session.canAddInput(input) else {session.commitConfiguration();throw NSError(domain:"Capture",code:1,userInfo:[NSLocalizedDescriptionKey:"Device input unavailable"])}
                    session.addInput(input)
                    if media == .video {
                        if session.canSetSessionPreset(.hd1280x720) {session.sessionPreset = .hd1280x720}
                        let output=AVCaptureVideoDataOutput()
                        output.alwaysDiscardsLateVideoFrames=true
                        output.videoSettings=[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]
                        guard session.canAddOutput(output) else {session.commitConfiguration();throw NSError(domain:"Capture",code:2,userInfo:[NSLocalizedDescriptionKey:"Camera output unavailable"])}
                        session.addOutput(output)
                        output.setSampleBufferDelegate(self,queue:self.videoQueue)
                    } else {
                        let output=AVCaptureAudioDataOutput()
                        guard session.canAddOutput(output) else {session.commitConfiguration();throw NSError(domain:"Capture",code:3,userInfo:[NSLocalizedDescriptionKey:"Microphone output unavailable"])}
                        session.addOutput(output)
                        output.setSampleBufferDelegate(self,queue:self.audioQueue)
                    }
                    session.commitConfiguration()
                    session.startRunning()
                    guard session.isRunning else {throw NSError(domain:"Capture",code:4,userInfo:[NSLocalizedDescriptionKey:"Capture session could not start"])}
                    if media == .video {self.videoSession=session} else {self.audioSession=session}
                } catch {errorMessage=error.localizedDescription}
                DispatchQueue.main.async {completion(errorMessage)}
            }
        }
        switch AVCaptureDevice.authorizationStatus(for:media) {
        case .authorized: open(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for:media,completionHandler:open)
        default: open(false)
        }
    }
    func stop(_ media: AVMediaType, completion: @escaping () -> Void) {
        sessionQueue.async {
            if media == .video {
                self.videoSession?.stopRunning();self.videoSession=nil
                self.videoQueue.sync {
                    self.lock.lock();self.latest=nil;self.latestStamp=0;self.lock.unlock()
                    if let cache=self.cache {CVMetalTextureCacheFlush(cache,0)}
                }
            } else {
                self.audioSession?.stopRunning();self.audioSession=nil
                self.audioQueue.sync {
                    self.low=0;self.mid=0
                    self.lock.lock();self.audioBands=(0,0,0,0);self.audioStamp=0;self.lock.unlock()
                }
            }
            DispatchQueue.main.async {completion()}
        }
    }
    // Called exclusively by the export worker; the audio callback owns the writer.
    func beginRecording(to url: URL,duration: Double) {
        audioQueue.sync {
            recordURL=url;recordFile=nil;recordError=nil;recordFrames=0;recordDuration=duration
        }
    }
    func endRecording() -> String? {
        return audioQueue.sync {
            recordURL=nil;recordFile=nil
            return recordError ?? (recordFrames>0 ? nil : "No microphone samples received during export")
        }
    }
    func captureOutput(_ output: AVCaptureOutput,didOutput sampleBuffer: CMSampleBuffer,from connection: AVCaptureConnection) {
        if output is AVCaptureVideoDataOutput {
            guard let pixel=CMSampleBufferGetImageBuffer(sampleBuffer) else {return}
            let w=CVPixelBufferGetWidth(pixel),h=CVPixelBufferGetHeight(pixel)
            var cvTexture: CVMetalTexture?
            if let cache=cache {
                CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault,cache,pixel,nil,.bgra8Unorm,w,h,0,&cvTexture)
            }
            let captured: CameraFrame
            if let backing=cvTexture,let texture=CVMetalTextureGetTexture(backing) {
                captured=CameraFrame(texture:texture,backing:backing,pixels:pixel)
            } else {
                // Some external capture devices do not deliver IOSurface-backed pixel buffers.
                let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
                desc.storageMode = .shared;desc.usage = .shaderRead
                guard let texture=device.makeTexture(descriptor:desc),
                      CVPixelBufferLockBaseAddress(pixel,.readOnly)==kCVReturnSuccess else {return}
                defer {CVPixelBufferUnlockBaseAddress(pixel,.readOnly)}
                guard let bytes=CVPixelBufferGetBaseAddress(pixel) else {return}
                texture.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:bytes,bytesPerRow:CVPixelBufferGetBytesPerRow(pixel))
                captured=CameraFrame(texture:texture,backing:nil,pixels:pixel)
            }
            lock.lock();latest=captured;latestStamp=ProcessInfo.processInfo.systemUptime;lock.unlock()
            return
        }
        guard let description=CMSampleBufferGetFormatDescription(sampleBuffer) else {return}
        let format=AVAudioFormat(cmAudioFormatDescription:description)
        let n=CMSampleBufferGetNumSamples(sampleBuffer)
        guard n>0,n<=Int(Int32.max),format.sampleRate>0,format.channelCount>0,
              let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(n)) else {return}
        pcm.frameLength=AVAudioFrameCount(n)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer,at:0,frameCount:Int32(n),into:pcm.mutableAudioBufferList)==noErr else {return}
        let channels=Int(format.channelCount)
        let stride=format.isInterleaved ? channels : 1
        let floats=pcm.floatChannelData
        let shorts=pcm.int16ChannelData
        let ints=pcm.int32ChannelData
        guard floats != nil || shorts != nil || ints != nil else {return}
        var recording: AVAudioPCMBuffer?
        if recordURL != nil && recordError == nil && Double(recordFrames)<recordDuration*format.sampleRate,
           let mono=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:format.sampleRate,channels:1,interleaved:false) {
            if recordFile == nil, let url=recordURL {
                do {recordFile=try AVAudioFile(forWriting:url,settings:mono.settings,commonFormat:.pcmFormatFloat32,interleaved:false)}
                catch {recordError=error.localizedDescription}
            }
            recording=AVAudioPCMBuffer(pcmFormat:mono,frameCapacity:AVAudioFrameCount(n))
            recording?.frameLength=AVAudioFrameCount(n)
        }
        let dest=recording?.floatChannelData?[0]
        let alphaLow=Float(min(1,2*Double.pi*180/format.sampleRate))
        let alphaMid=Float(min(1,2*Double.pi*2200/format.sampleRate))
        var sum: Float=0,b: Float=0,m: Float=0,h: Float=0
        for i in 0..<n {
            var v: Float=0
            for c in 0..<channels {
                let ci=format.isInterleaved ? 0 : c
                let j=i*stride+(format.isInterleaved ? c : 0)
                if let f=floats {v+=f[ci][j]}
                else if let f=shorts {v+=Float(f[ci][j])/32768}
                else if let f=ints {v+=Float(f[ci][j])/2147483648}
            }
            v /= Float(channels)
            dest?[i]=v
            low+=(v-low)*alphaLow;mid+=(v-mid)*alphaMid
            let middle=mid-low,high=v-mid
            sum+=v*v;b+=low*low;m+=middle*middle;h+=high*high
        }
        let k=1/Float(n)
        let newBands=(min(1,sqrt(sum*k)*5),min(1,sqrt(b*k)*8),min(1,sqrt(m*k)*8),min(1,sqrt(h*k)*12))
        lock.lock()
        audioBands=(audioBands.0 * 0.35+newBands.0 * 0.65,audioBands.1 * 0.35+newBands.1 * 0.65,audioBands.2 * 0.35+newBands.2 * 0.65,audioBands.3 * 0.35+newBands.3 * 0.65)
        audioStamp=ProcessInfo.processInfo.systemUptime
        lock.unlock()
        if let recording=recording,let file=recordFile {
            do {
                let remaining=max(0,Int64((recordDuration*format.sampleRate).rounded())-recordFrames)
                recording.frameLength=AVAudioFrameCount(min(Int64(n),remaining))
                if recording.frameLength>0 {try file.write(from:recording);recordFrames+=AVAudioFramePosition(recording.frameLength)}
            }
            catch {recordError=error.localizedDescription;recordFile=nil}
        }
    }
}

// Every output (preview, preset thumbnail and MP4) goes through the same Metal passes.
final class FramePipelines {
    let flat: MTLRenderPipelineState
    let solid: MTLRenderPipelineState
    let points: MTLRenderPipelineState
    let postFX: MTLRenderPipelineState
    let depth: MTLDepthStencilState
    let empty: MTLTexture
    init(device: MTLDevice, format: MTLPixelFormat) throws {
        let library=try device.makeLibrary(source:shader,options:nil)
        func pipeline(_ v: String,_ f: String, usesDepth: Bool) throws -> MTLRenderPipelineState {
            let d=MTLRenderPipelineDescriptor()
            d.vertexFunction=library.makeFunction(name:v)
            d.fragmentFunction=library.makeFunction(name:f)
            d.colorAttachments[0].pixelFormat=format
            if usesDepth {d.depthAttachmentPixelFormat = .depth32Float}
            return try device.makeRenderPipelineState(descriptor:d)
        }
        flat=try pipeline("vertexMain","fragmentMain",usesDepth:false)
        solid=try pipeline("geoVertex","geoSolid",usesDepth:true)
        points=try pipeline("geoVertex","geoPoint",usesDepth:true)
        postFX=try pipeline("vertexMain","livePostFX",usesDepth:false)
        let dd=MTLDepthStencilDescriptor()
        dd.depthCompareFunction = .less
        dd.isDepthWriteEnabled=true
        let td=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:1,height:1,mipmapped:false)
        td.storageMode = .shared;td.usage = .shaderRead
        guard let dp=device.makeDepthStencilState(descriptor:dd),let texture=device.makeTexture(descriptor:td) else {
            throw NSError(domain:"Metal",code:1,userInfo:[NSLocalizedDescriptionKey:"Unable to allocate geometry resources"])
        }
        depth=dp;empty=texture
        var black: UInt32=0xff000000
        texture.replace(region:MTLRegionMake2D(0,0,1,1),mipmapLevel:0,withBytes:&black,bytesPerRow:4)
    }
}
final class FrameRenderer {
    let device: MTLDevice
    let pipelines: FramePipelines
    // One cache per consumer; never share mutable render targets between preview and export queues.
    private var sourceTarget: MTLTexture?
    private var geometryTarget: MTLTexture?
    private var depthTarget: MTLTexture?
    private var postA:MTLTexture?
    private var postB:MTLTexture?
    private var postHistory:MTLTexture?
    // Preview only: two alternating history textures keep the input from the
    // last displayed frame available for a high-resolution still.
    private let retainInputHistory:Bool
    private var historySpare:MTLTexture?
    private(set) var lastInputHistory:MTLTexture?
    private var historyValid=false
    func resetHistory() {historyValid=false;lastInputHistory=nil}
    init(device: MTLDevice,pipelines: FramePipelines,retainInputHistory:Bool=false) {
        self.device=device;self.pipelines=pipelines;self.retainInputHistory=retainInputHistory
    }
    private func target(_ old: MTLTexture?,width: Int,height: Int,format: MTLPixelFormat,usage: MTLTextureUsage) -> MTLTexture? {
        if let old=old,old.width==width,old.height==height,old.pixelFormat==format {return old}
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:width,height:height,mipmapped:false)
        d.storageMode = .private;d.usage=usage
        return device.makeTexture(descriptor:d)
    }
    private func pass(_ output: MTLTexture) -> MTLRenderPassDescriptor {
        let p=MTLRenderPassDescriptor()
        p.colorAttachments[0].texture=output
        p.colorAttachments[0].loadAction = .clear
        p.colorAttachments[0].storeAction = .store
        p.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1)
        return p
    }
    private func flat(_ command: MTLCommandBuffer,output: MTLTexture,params: Params,liquid: LiquidSettings,packed: [SIMD4<Float>],source: MTLTexture) -> Bool {
        guard let encoder=command.makeRenderCommandEncoder(descriptor:pass(output)) else {return false}
        var p=params,l=liquid
        encoder.setRenderPipelineState(pipelines.flat)
        encoder.setFragmentBytes(&p,length:MemoryLayout<Params>.stride,index:0)
        encoder.setFragmentBytes(&l,length:MemoryLayout<LiquidSettings>.stride,index:1)
        packed.withUnsafeBytes {raw in
            encoder.setFragmentBytes(raw.baseAddress!,length:raw.count,index:2)
        }
        encoder.setFragmentTexture(source,index:0)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        encoder.endEncoding()
        return true
    }
    private func postPass(_ command:MTLCommandBuffer,source:MTLTexture,history:MTLTexture,output:MTLTexture,
                          mode:Int,amount:Float,time:Float,fade:SIMD4<Float> = SIMD4<Float>(0,0,0,1))->Bool {
        guard let encoder=command.makeRenderCommandEncoder(descriptor:pass(output)) else {return false}
        var uniforms=SIMD4<Float>(Float(mode),amount,time,0)
        var fadeUniform=fade
        encoder.setRenderPipelineState(pipelines.postFX)
        encoder.setFragmentTexture(source,index:0)
        encoder.setFragmentTexture(history,index:1)
        encoder.setFragmentBytes(&uniforms,length:MemoryLayout<SIMD4<Float>>.stride,index:0)
        encoder.setFragmentBytes(&fadeUniform,length:MemoryLayout<SIMD4<Float>>.stride,index:1)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        encoder.endEncoding()
        return true
    }
    private func copyTexture(_ command:MTLCommandBuffer,from:MTLTexture,to:MTLTexture)->Bool {
        guard let blit=command.makeBlitCommandEncoder() else {return false}
        let origin=MTLOrigin(x:0,y:0,z:0)
        let size=MTLSize(width:from.width,height:from.height,depth:1)
        blit.copy(from:from,sourceSlice:0,sourceLevel:0,sourceOrigin:origin,sourceSize:size,
                  to:to,destinationSlice:0,destinationLevel:0,destinationOrigin:origin)
        blit.endEncoding()
        return true
    }
    func encode(_ command:MTLCommandBuffer,output:MTLTexture,params:Params,liquid:LiquidSettings,packed:[SIMD4<Float>],
                geometry:GeometrySettings,camera:CameraFrame?,postFX:PostFXSettings=PostFXSettings(),historyOverride:MTLTexture?=nil)->Bool {
        let active=postFX.activeEffects
        lastInputHistory=nil
        if active.isEmpty {
            historyValid=false;historySpare=nil
            // No extra allocation or passes when the post rack is bypassed/off.
            return encodeScene(command,output:output,params:params,liquid:liquid,packed:packed,geometry:geometry,camera:camera)
        }
        let w=output.width,h=output.height,format=output.pixelFormat
        postA=target(postA,width:w,height:h,format:format,usage:[.renderTarget,.shaderRead])
        guard let a=postA else {return false}
        let temporal=active.contains(where:{$0.0==10 || $0.0==11 || $0.0==13})
        let needsFade=params.fadeSeconds>0.0001
        let needsScratch=active.count>1 || temporal || needsFade
        if needsScratch {postB=target(postB,width:w,height:h,format:format,usage:[.renderTarget,.shaderRead])}
        if needsScratch && postB == nil {return false}
        var base=params;base.fadeSeconds=0
        guard encodeScene(command,output:a,params:base,liquid:liquid,packed:packed,geometry:geometry,camera:camera) else {return false}
        var history=pipelines.empty
        var usedPreviousHistory=false
        if temporal {
            if postHistory?.width != w || postHistory?.height != h || postHistory?.pixelFormat != format {historyValid=false}
            postHistory=target(postHistory,width:w,height:h,format:format,usage:[.renderTarget,.shaderRead])
            guard let previous=postHistory else {return false}
            if let frozen=historyOverride {
                history=frozen
                usedPreviousHistory=true
            } else {
                history=previous;usedPreviousHistory=historyValid
                if !historyValid {
                    // First frame after activation/resize: seed from the current
                    // unprocessed scene, just as QBRiQ does on frame zero.
                    guard copyTexture(command,from:a,to:history) else {return false}
                }
            }
        } else {historyValid=false;historySpare=nil}
        var input=a
        for (index,effect) in active.enumerated() {
            let isLast=index==active.count-1
            let finalDirect=isLast && !temporal && !needsFade
            let dest:MTLTexture
            if finalDirect {dest=output}
            else if input === a {
                guard let b=postB else {return false};dest=b
            } else {dest=a}
            guard postPass(command,source:input,history:history,output:dest,mode:effect.0,amount:effect.1,time:params.time*params.speed) else {
                historyValid=false;return false
            }
            input=dest
        }
        if temporal {
            if retainInputHistory {
                historySpare=target(historySpare,width:w,height:h,format:format,usage:[.renderTarget,.shaderRead])
            }
            if retainInputHistory,let next=historySpare {
                guard copyTexture(command,from:input,to:next) else {historyValid=false;return false}
                // The old input and new output alternate. The previous buffer
                // is read by a still command before the next preview write.
                historySpare=postHistory;postHistory=next
                if usedPreviousHistory {lastInputHistory=history}
            } else {
                guard let destination=postHistory,copyTexture(command,from:input,to:destination) else {historyValid=false;return false}
            }
        }
        if temporal || needsFade {
            var factor:Float=1
            if needsFade {
                let t=min(1,max(0,params.time/params.fadeSeconds))
                factor=t*t*(3-2*t)
            }
            let fade=SIMD4<Float>(params.fadeRed,params.fadeGreen,params.fadeBlue,factor)
            guard postPass(command,source:input,history:pipelines.empty,output:output,mode:14,amount:0,time:params.time,fade:fade) else {
                historyValid=false;return false
            }
        }
        historyValid=temporal
        return true
    }
    private func encodeScene(_ command: MTLCommandBuffer,output: MTLTexture,params: Params,liquid: LiquidSettings,packed: [SIMD4<Float>],geometry: GeometrySettings,camera: CameraFrame?) -> Bool {
        var u=params
        if u.sourceMode>0.5 && camera == nil {u.sourceMode=0}
        let source=camera?.texture ?? pipelines.empty
        if let frame=camera {command.addCompletedHandler { _ in withExtendedLifetime(frame) {} }}
        let mode=max(0,min(6,geometry.mode))
        guard mode>0 else {
            return flat(command,output:output,params:u,liquid:liquid,packed:packed,source:source)
        }
        let w=output.width,h=output.height
        // The geometry samples a bounded colour/depth texture, rather than shading
        // a full-resolution 8K image just to sample a relatively small vertex grid.
        let f=min(1.0,1080.0/Double(max(w,h)))
        let sw=max(1,Int(Double(w)*f)),sh=max(1,Int(Double(h)*f))
        sourceTarget=target(sourceTarget,width:sw,height:sh,format:output.pixelFormat,usage:[.renderTarget,.shaderRead])
        depthTarget=target(depthTarget,width:w,height:h,format:.depth32Float,usage:.renderTarget)
        guard let surface=sourceTarget,let depthTexture=depthTarget else {return false}
        let needsFinal=u.halftoneEnabled>0.5 || u.fadeSeconds>0.0001
        var base=u
        base.halftoneEnabled=0;base.fadeSeconds=0
        guard flat(command,output:surface,params:base,liquid:liquid,packed:packed,source:source) else {return false}
        let drawn: MTLTexture
        if needsFinal {
            geometryTarget=target(geometryTarget,width:w,height:h,format:output.pixelFormat,usage:[.renderTarget,.shaderRead])
            guard let intermediate=geometryTarget else {return false}
            drawn=intermediate
        } else {drawn=output}
        let rp=pass(drawn)
        let bg=geometry.background.count==3 ? geometry.background : [0.063,0.067,0.082]
        rp.colorAttachments[0].clearColor=MTLClearColorMake(Double(bg[0]),Double(bg[1]),Double(bg[2]),1)
        rp.depthAttachment.texture=depthTexture
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.storeAction = .dontCare
        rp.depthAttachment.clearDepth=1
        let v=geometry.values.count==9 ? geometry.values : GeometrySettings().values
        // Preserve the QBRiQ uniform indices; both stages consume the same array.
        var a=[Float](repeating:0,count:55)
        a[0]=Float(w);a[1]=Float(h);a[2]=u.time;a[13]=u.audioVolume
        a[40]=Float(mode);a[41]=Float(max(0,min(5,geometry.depthSource)))
        a[42]=max(8,min(200,v[0].rounded()))
        for i in 1..<9 {a[42+i]=v[i]}
        a[51]=geometry.invert ? 1 : 0
        a[52]=bg[0];a[53]=bg[1];a[54]=bg[2]
        let nx=Int(a[42]),ny=min(512,max(2,Int((a[42]*Float(h)/Float(w)).rounded())))
        let sheet=mode==3 || mode==6,point=mode==1 || mode==5
        guard let encoder=command.makeRenderCommandEncoder(descriptor:rp) else {return false}
        encoder.setRenderPipelineState(point ? pipelines.points : pipelines.solid)
        encoder.setDepthStencilState(pipelines.depth)
        encoder.setCullMode(.none)
        encoder.setVertexTexture(surface,index:0)
        a.withUnsafeBytes { raw in
            encoder.setVertexBytes(raw.baseAddress!,length:raw.count,index:2)
            if point {encoder.setFragmentBytes(raw.baseAddress!,length:raw.count,index:2)}
        }
        encoder.drawPrimitives(type:point ? .point : .triangle,vertexStart:0,vertexCount:point ? 1 : (sheet ? 6 : 36),instanceCount:sheet ? (nx-1)*(ny-1) : nx*ny)
        encoder.endEncoding()
        if needsFinal {
            u.sourceMode=3;u.pixelation=1;u.pointerEnabled=0;u.mouseActive=0
            return flat(command,output:output,params:u,liquid:LiquidSettings(),packed:packed,source:drawn)
        }
        return true
    }
}

final class Renderer: NSObject, MTKViewDelegate {
    let queue: MTLCommandQueue
    var post=Params(time:0,speed:0,turbulence:0,scale:0,aspect:1,mode:0,mouseX:0,mouseY:0,mouseDown:0,mouseActive:0,nextMode:0,blend:0,fadeSeconds:0,fadeRed:0,fadeGreen:0,fadeBlue:0)
    var audioAnalysis: AudioAnalysis?
    var audioTime: Double = 0
    var audioIsPlaying = false
    var liquidSettings=LiquidSettings()
    let liquidSimulation=LiquidSimulation()
    let pipelines: FramePipelines
    let frameRenderer: FrameRenderer
    private let frameLock=NSLock()
    private var snapshotCache:MTLTexture?
    private var latestSnapshotTexture:MTLTexture?
    private var latestSnapshotScene:SnapshotScene?
    let capture: CaptureSource
    var cameraEnabled = false
    var visualKind=0 // 0 procedural, 1 linked video, 2 live camera / camera takes
    var visualFileURL:URL?
    var visualFileLoops=true
    var visualFileStarted=ProcessInfo.processInfo.systemUptime
    var audioClockLinked=false
    let movieReader:VisualMoviePreview
    var microphoneEnabled = false
    var cameraSettings=CameraSettings()
    var geometry=GeometrySettings()
    var postFX=PostFXSettings()
    private var recordedRevision:UInt64=0
    private var lastRecordedRevision:UInt64=UInt64.max
    private var lastRecordedSize=CGSize.zero
    private var lastVisualRevision:UInt64=UInt64.max
    var recordedFrame:AutomationFrame? {didSet {recordedRevision &+= 1}}
    let start = ProcessInfo.processInfo.systemUptime
    var speed: Float
    var turbulence: Float
    var scale: Float
    var mode: Int32
    private var sourceMode: Int32
    private var targetMode: Int32
    private var fromSpeed: Float
    private var fromTurbulence: Float
    private var fromScale: Float
    private var toSpeed: Float
    private var toTurbulence: Float
    private var toScale: Float
    private var transitionStart: Double = 0
    private var transitionLength: Double = 0
    var transitionDuration: Double = 2.0
    init?(view: MTKView, speed: Float, turbulence: Float, scale: Float, mode: Int32) {
        guard let device=view.device, let queue=device.makeCommandQueue() else { return nil }
        do {
            let p=try FramePipelines(device:device,format:view.colorPixelFormat)
            self.pipelines=p
            self.frameRenderer=FrameRenderer(device:device,pipelines:p,retainInputHistory:true)
        } catch {
            fputs("Metal shader error: \(error)\n",stderr)
            let alert=NSAlert()
            alert.messageText="Metal shader compilation failed"
            alert.informativeText=error.localizedDescription
            alert.runModal()
            return nil
        }
        self.capture=CaptureSource(device:device)
        self.movieReader=VisualMoviePreview(device:device)
        self.queue=queue
        self.speed=speed;self.turbulence=turbulence;self.scale=scale;self.mode=mode
        self.sourceMode=mode;self.targetMode=mode
        self.fromSpeed=speed;self.fromTurbulence=turbulence;self.fromScale=scale
        self.toSpeed=speed;self.toTurbulence=turbulence;self.toScale=scale
        super.init()
    }
    private func fraction(_ now: Double) -> Float {
        if transitionLength <= 0 { return 1 }
        return Float(min(1, max(0, (now - transitionStart) / transitionLength)))
    }
    func currentParams(time: Float, aspect: Float, mouseX: Float = 0.5,
                       mouseY: Float = 0.5, mouseDown: Float = 0,
                       mouseActive: Float = 0) -> Params {
        let f = fraction(ProcessInfo.processInfo.systemUptime)
        if f >= 1 && (sourceMode != targetMode || transitionLength > 0) {
            sourceMode = targetMode
            fromSpeed = toSpeed
            fromTurbulence = toTurbulence
            fromScale = toScale
            transitionLength = 0
        }
        let eased = f * f * (3 - 2 * f)
        let blend = sourceMode == targetMode ? Float(0) : eased
        var output=Params(time:time,
                      speed:fromSpeed+(toSpeed-fromSpeed)*eased,
                      turbulence:fromTurbulence+(toTurbulence-fromTurbulence)*eased,
                      scale:fromScale+(toScale-fromScale)*eased,
                      aspect:aspect,mode:sourceMode,
                      mouseX:mouseX,mouseY:mouseY,mouseDown:mouseDown,
                      mouseActive:mouseActive,nextMode:targetMode,blend:blend,
                      fadeSeconds:0,fadeRed:0,fadeGreen:0,fadeBlue:0)
        output.exposure=post.exposure;output.saturation=post.saturation;output.hue=post.hue
        output.contrast=post.contrast;output.threshold=post.threshold;output.sharpness=post.sharpness
        output.pixelation=post.pixelation;output.halftoneSize=post.halftoneSize
        output.halftoneShape=post.halftoneShape;output.halftoneGrid=post.halftoneGrid
        output.halftoneEnabled=post.halftoneEnabled;output.halftoneGain=post.halftoneGain
        output.colorLow=post.colorLow;output.colorHigh=post.colorHigh
        output.audioReactive=post.audioReactive;output.pointerEnabled=post.pointerEnabled
        output.sourceMode=visualKind==1 || (visualKind==2 && cameraEnabled) ? cameraSettings.mode : 0
        output.sourceMix=cameraSettings.mix ?? 1
        output.sourceStrength=cameraSettings.strength
        output.sourceMirror=cameraSettings.mirrored ? 1 : 0
        if microphoneEnabled {
            let b=capture.bands()
            output.audioVolume=b.0;output.audioBass=b.1;output.audioMid=b.2;output.audioTreble=b.3
        } else if audioIsPlaying,let analysis=audioAnalysis {
            let b=analysis.at(audioTime)
            output.audioVolume=b.0;output.audioBass=b.1;output.audioMid=b.2;output.audioTreble=b.3
        }
        return output
    }
    func apply(_ preset: Preset) {
        let now = ProcessInfo.processInfo.systemUptime
        let current = currentParams(time:0,aspect:1)
        // If interrupted, restart from the nearest endpoint. Intermediate
        // interruption cannot be exact without retaining the full old field.
        sourceMode = current.blend >= 0.5 ? targetMode : sourceMode
        targetMode = preset.mode
        fromSpeed = current.speed; fromTurbulence = current.turbulence; fromScale = current.scale
        toSpeed = preset.speed; toTurbulence = preset.turbulence; toScale = preset.scale
        speed=preset.speed; turbulence=preset.turbulence; scale=preset.scale; mode=preset.mode
        transitionStart = now
        transitionLength = transitionDuration
        if transitionDuration <= 0 { sourceMode=targetMode;fromSpeed=toSpeed;fromTurbulence=toTurbulence;fromScale=toScale }
    }
    func setLive(speed: Float, turbulence: Float, scale: Float, mode: Int32) {
        if mode != self.mode {
            apply(Preset(name:"Live",mode:mode,speed:speed,turbulence:turbulence,scale:scale))
        } else {
            self.speed=speed; self.turbulence=turbulence; self.scale=scale
            fromSpeed=speed; toSpeed=speed
            fromTurbulence=turbulence; toTurbulence=turbulence
            fromScale=scale; toScale=scale
        }
    }
    func visualSourceFrame(automation:AutomationFrame?)->CameraFrame? {
        if let a=automation {
            if a.previewLiveCamera && cameraEnabled {return capture.frame()}
            if let sample=a.visualSample {return movieReader.frame(sample)}
            return nil
        }
        if visualKind==2 {return cameraEnabled ? capture.frame() : nil}
        if visualKind==1,let url=visualFileURL {
            let t=audioClockLinked ? audioTime : ProcessInfo.processInfo.systemUptime-visualFileStarted
            return movieReader.frame(VisualSample(url:url,time:t,loop:visualFileLoops))
        }
        return nil
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    var snapshotSize:SnapshotSize? {
        frameLock.lock();defer {frameLock.unlock()}
        return latestSnapshotScene?.size
    }
    func makeSnapshot(custom:SnapshotSize?) throws->SnapshotReadback {
        frameLock.lock();defer {frameLock.unlock()}
        guard let frame=latestSnapshotScene else {throw SnapshotError.unavailable}
        let size=custom ?? frame.size
        guard size.valid else {throw SnapshotError.invalidSize}
        let device=queue.device
        guard let command=queue.makeCommandBuffer() else {throw SnapshotError.encoding}
        let texture:MTLTexture
        if custom==nil {
            guard let native=latestSnapshotTexture else {throw SnapshotError.allocation}
            texture=native
        } else {
            // Custom render is independent of the preview renderer, liquid
            // simulation and timeline; it never advances or changes them.
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:size.width,height:size.height,mipmapped:false)
            d.storageMode = .private;d.usage = .renderTarget
            guard let target=device.makeTexture(descriptor:d) else {throw SnapshotError.allocation}
            let still=FrameRenderer(device:device,pipelines:pipelines)
            guard frame.encode(command,output:target,renderer:still) else {throw SnapshotError.encoding}
            command.addCompletedHandler {_ in withExtendedLifetime(still) {}}
            texture=target
        }
        let snapshot=try SnapshotReadback(device:device,command:command,texture:texture)
        command.commit()
        return snapshot
    }
    private func snapshotTarget(for texture:MTLTexture)->MTLTexture? {
        if let old=snapshotCache,old.width==texture.width,old.height==texture.height,old.pixelFormat==texture.pixelFormat {return old}
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:texture.pixelFormat,width:texture.width,height:texture.height,mipmapped:false)
        d.storageMode = .private;d.usage = .shaderRead
        snapshotCache=queue.device.makeTexture(descriptor:d)
        return snapshotCache
    }
    func draw(in view: MTKView) {
        frameLock.lock();defer {frameLock.unlock()}
        let automation=recordedFrame
        let visualRevision=movieReader.revision
        if let automation=automation,!automation.previewLiveCamera && lastRecordedRevision==recordedRevision &&
            lastRecordedSize==view.drawableSize && (automation.visualSample==nil || visualRevision==lastVisualRevision) {return}
        guard let drawable=view.currentDrawable,let buffer=queue.makeCommandBuffer() else {return}
        let interactive = view as? InteractiveView
        var params=currentParams(time:Float(ProcessInfo.processInfo.systemUptime-start),
                                 aspect:Float(view.drawableSize.width/max(view.drawableSize.height,1)),
                                 mouseX:interactive?.pointer.x ?? 0.5,
                                 mouseY:interactive?.pointer.y ?? 0.5,
                                 mouseDown:interactive?.pressed ?? 0,
                                 mouseActive:interactive?.pointerActive ?? 0)
        if let automation=automation {
            params=automation.params
            params.aspect=Float(view.drawableSize.width/max(view.drawableSize.height,1))
        }
        var liquid=automation?.liquid ?? liquidSettings
        liquid.count=liquid.enabled>0.5 ? Float(min(32,max(1,Int(liquid.density*32)))) : 0
        liquidSimulation.advance(to:Double(params.time),settings:liquid)
        let packed=liquidSimulation.state.drops+liquidSimulation.state.trails
        let geom=automation?.geometry ?? geometry
        let fx=automation?.fx ?? postFX
        let camera=visualSourceFrame(automation:automation)
        // Render to the actual full-resolution drawable, as in 0.1.7.
        // The PNG cache is a one-way, same-size GPU copy of the finished image;
        // it cannot affect the pixels presented on screen.
        let output=drawable.texture
        params.aspect=Float(output.width)/Float(output.height)
        guard frameRenderer.encode(buffer,output:output,params:params,liquid:liquid,
                                   packed:packed,geometry:geom,camera:camera,postFX:fx) else {return}
        latestSnapshotTexture=nil
        if let native=snapshotTarget(for:output),let blit=buffer.makeBlitCommandEncoder() {
            blit.copy(from:output,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),
                      sourceSize:MTLSize(width:output.width,height:output.height,depth:1),
                      to:native,destinationSlice:0,destinationLevel:0,destinationOrigin:MTLOrigin(x:0,y:0,z:0))
            blit.endEncoding()
            latestSnapshotTexture=native
        }
        latestSnapshotScene=SnapshotScene(params:params,liquid:liquid,packed:packed,geometry:geom,camera:camera,
                                          postFX:fx,history:frameRenderer.lastInputHistory,
                                          size:SnapshotSize(width:output.width,height:output.height))
        buffer.present(drawable)
        buffer.commit()
        if automation != nil {lastRecordedRevision=recordedRevision;lastRecordedSize=view.drawableSize;lastVisualRevision=visualRevision}
    }
}
// A separate, original performance console. The compact overlay remains the
// authoritative control model, so presets, keyboard changes and both interfaces
// operate on the exact same renderer, capture devices and export state.
private let livePlayTint=NSColor(deviceRed:0.12,green:0.67,blue:0.43,alpha:1)
private let liveAccent=NSColor(deviceRed:0.30,green:0.88,blue:0.77,alpha:1)
private let liveBackground=NSColor(deviceRed:0.045,green:0.052,blue:0.065,alpha:1)
private let liveCardColor=NSColor(deviceRed:0.085,green:0.096,blue:0.115,alpha:1)
private let livePadColor=NSColor(deviceRed:0.13,green:0.15,blue:0.18,alpha:1)
private let liveMuted=NSColor(deviceRed:0.68,green:0.73,blue:0.79,alpha:1)

private func liveLabel(_ value:String,_ size:CGFloat=16,_ weight:NSFont.Weight = .medium) -> NSTextField {
    let label=NSTextField(labelWithString:value)
    label.font=NSFont.systemFont(ofSize:size,weight:weight)
    label.textColor = .white
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines=1
    return label
}
private func fireControl(_ source:NSControl) {
    if let action=source.action {_=source.sendAction(action,to:source.target)}
}
private final class LiveFlippedView:NSView {
    override var isFlipped:Bool {true}
}
private final class LivePadButton:NSButton {
    var onTap:((LivePadButton)->Void)?
    private var displayTitle=""
    private var activeStyle=false
    private var tint: NSColor
    private var swatch: Bool
    private let titleSize:CGFloat
    private let prominent:Bool
    init(_ title:String,tint:NSColor=liveAccent,swatch:Bool=false,titleSize:CGFloat=16,prominent:Bool=false,onTap:((LivePadButton)->Void)?=nil) {
        self.tint=tint;self.swatch=swatch;self.onTap=onTap;self.titleSize=titleSize;self.prominent=prominent
        super.init(frame:.zero)
        setButtonType(.momentaryPushIn)
        isBordered=false
        wantsLayer=true
        layer?.cornerRadius=12
        layer?.borderWidth=1
        font=NSFont.systemFont(ofSize:17,weight:.semibold)
        target=self;action=#selector(tapped(_:))
        imagePosition = .imageLeft
        imageScaling = .scaleProportionallyDown
        present(title,selected:false,enabled:true,force:true)
    }
    required init?(coder:NSCoder) {fatalError("Programmatic UI")}
    @objc private func tapped(_ sender:NSButton) {
        _=window?.makeFirstResponder(nil)
        onTap?(self)
    }
    func present(_ text:String,selected:Bool=false,enabled:Bool=true,force:Bool=false) {
        if !force && displayTitle==text && activeStyle==selected && isEnabled==enabled {return}
        displayTitle=text;activeStyle=selected;isEnabled=enabled
        let paragraph=NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        attributedTitle=NSAttributedString(string:text,attributes:[
            .font:NSFont.systemFont(ofSize:titleSize,weight:prominent ? .bold : .semibold),
            .foregroundColor:enabled ? NSColor.white : liveMuted.withAlphaComponent(0.50),
            .paragraphStyle:paragraph])
        let base:NSColor
        if prominent {
            base=tint.blended(withFraction:selected ? 0.24 : 0.48,of:liveBackground) ?? tint
        } else {
            base=selected ? tint.withAlphaComponent(0.38) : (swatch ? tint.withAlphaComponent(0.25) : livePadColor)
        }
        layer?.backgroundColor=(enabled ? base : liveCardColor).cgColor
        layer?.borderColor=(enabled && (selected || prominent) ? tint.withAlphaComponent(selected ? 1 : 0.85) : (swatch && enabled ? tint.withAlphaComponent(0.70) : NSColor(white:1,alpha:0.08))).cgColor
        layer?.borderWidth=enabled && (selected || prominent) ? 2 : 1
    }
}

// One export state, shared by both control-window layouts. It is independent of
// the legacy status field (which also reports audio and input messages).
struct ExportActivity:Equatable {
    enum Phase:Equatable {case rendering, recording, finalizing, saved, failed}
    var phase:Phase
    var fileName:String
    var fraction:Double
    var active:Bool {phase == .rendering || phase == .recording || phase == .finalizing}
    var title:String {
        switch phase {
        case .rendering:return "Rendering video"
        case .recording:return "Recording live"
        case .finalizing:return "Finalizing video / audio"
        case .saved:return "Export complete"
        case .failed:return "Export failed"
        }
    }
    var percent:Int {Int(min(1,max(0,fraction))*100)}
}

// A non-scrolling export readout; it does not depend on the Metal draw loop.
private final class ExportActivityView:NSView {
    override var isFlipped:Bool {true}
    static let height:CGFloat=50
    private let label=liveLabel("",14,.semibold)
    private let percent=liveLabel("",16,.bold)
    private let bar=NSProgressIndicator(frame:.zero)
    private let clear=LivePadButton("Dismiss",titleSize:12)
    private var activity:ExportActivity?
    var onDismiss:(()->Void)?
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true;layer?.cornerRadius=10
        layer?.backgroundColor=liveCardColor.cgColor
        layer?.borderWidth=1;layer?.borderColor=liveAccent.withAlphaComponent(0.30).cgColor
        percent.alignment = .right
        percent.font=NSFont.monospacedDigitSystemFont(ofSize:16,weight:.bold)
        bar.style = .bar;bar.isIndeterminate=false;bar.minValue=0;bar.maxValue=1
        clear.onTap={ [weak self] _ in self?.onDismiss?() }
        for view in [label,percent,bar,clear] as [NSView] {addSubview(view)}
        isHidden=true
    }
    required init?(coder:NSCoder) {fatalError("Programmatic UI")}
    // Return true when parent layout needs to make or release space.
    @discardableResult func update(_ state:ExportActivity?)->Bool {
        let changed=isHidden != (state==nil)
        if !changed && activity==state {return false}
        activity=state;isHidden=state==nil
        guard let state=state else {return changed}
        label.stringValue=state.title+"  ·  "+state.fileName
        label.toolTip=label.stringValue
        percent.stringValue=state.phase == .failed ? "Failed" : "\(state.percent)%"
        percent.textColor=state.phase == .failed ? recRed : liveAccent
        bar.doubleValue=state.fraction
        clear.isHidden=state.active
        needsLayout=true
        return changed
    }
    override func layout() {
        super.layout()
        let w=bounds.width
        let showDismiss=activity?.active==false
        let right:CGFloat=showDismiss ? 100 : 12
        label.frame=NSRect(x:12,y:5,width:max(1,w-right-86),height:21)
        percent.frame=NSRect(x:max(12,w-right-78),y:5,width:78,height:21)
        bar.frame=NSRect(x:12,y:29,width:max(1,w-right-12),height:12)
        clear.frame=NSRect(x:max(0,w-92),y:8,width:80,height:34)
    }
}

// A full-width, touch-sized fader: direct clicks, drag and Shift-fine drag.
// Exact numeric input remains available beside every fader.
private final class LiveTrack:NSView {
    override var isFlipped:Bool {true}
    var normalized:Double=0 {didSet {if abs(oldValue-normalized)>0.0001 {needsDisplay=true}}}
    var onValue:((Double)->Void)?
    private var previousX:CGFloat=0
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        let rect=bounds.insetBy(dx:0,dy:2)
        livePadColor.setFill()
        NSBezierPath(roundedRect:rect,xRadius:9,yRadius:9).fill()
        let area=rect.insetBy(dx:5,dy:5)
        let frac=CGFloat(min(1,max(0,normalized)))
        let filled=NSRect(x:area.minX,y:area.minY,width:area.width*frac,height:area.height)
        if filled.width>0.5 {
            liveAccent.withAlphaComponent(0.43).setFill()
            NSBezierPath(roundedRect:filled,xRadius:min(5,filled.width/2),yRadius:5).fill()
        }
        let x=area.minX+area.width*frac
        liveAccent.setFill()
        NSBezierPath(roundedRect:NSRect(x:x-2.5,y:rect.minY+4,width:5,height:rect.height-8),xRadius:2.5,yRadius:2.5).fill()
    }
    private func change(_ event:NSEvent,first:Bool) {
        let x=convert(event.locationInWindow,from:nil).x
        let range=max(1,bounds.width-10)
        let value:Double
        if event.modifierFlags.contains(.shift) {
            value=first ? normalized : normalized+Double((x-previousX)/range)*0.15
        } else {value=Double((x-5)/range)}
        previousX=x
        normalized=min(1,max(0,value))
        onValue?(normalized)
    }
    override func mouseDown(with event:NSEvent) {
        _=window?.makeFirstResponder(nil)
        change(event,first:true)
    }
    override func mouseDragged(with event:NSEvent) {change(event,first:false)}
}
private final class LiveFader:NSView {
    override var isFlipped:Bool {true}
    private let source:NSSlider
    private let caption:NSTextField
    private let field=NSTextField(string:"")
    private let track=LiveTrack()
    init(_ name:String,source:NSSlider) {
        self.source=source
        caption=liveLabel(name,16,.semibold)
        super.init(frame:.zero)
        field.font=NSFont.monospacedDigitSystemFont(ofSize:17,weight:.medium)
        field.alignment = .right
        field.isBezeled=true;field.bezelStyle = .roundedBezel
        field.textColor = .white;field.backgroundColor=livePadColor
        field.target=self;field.action=#selector(entered(_:))
        (field.cell as? NSTextFieldCell)?.sendsActionOnEndEditing=true
        addSubview(caption);addSubview(field);addSubview(track)
        track.toolTip="Drag or click. Hold Shift for fine adjustment."
        track.onValue={ [weak self] fraction in
            guard let self=self else {return}
            self.apply(self.source.minValue+(self.source.maxValue-self.source.minValue)*fraction)
        }
        sync()
    }
    required init?(coder:NSCoder) {fatalError("Programmatic UI")}
    override func layout() {
        super.layout()
        caption.frame=NSRect(x:0,y:2,width:max(0,bounds.width-88),height:24)
        field.frame=NSRect(x:max(0,bounds.width-84),y:0,width:84,height:28)
        let trackFrame=NSRect(x:0,y:33,width:bounds.width,height:max(22,bounds.height-33))
        if track.frame != trackFrame {track.frame=trackFrame;track.needsDisplay=true}
    }
    private func apply(_ value:Double) {
        if !source.isEnabled {return}
        source.doubleValue=min(source.maxValue,max(source.minValue,value))
        fireControl(source)
        sync()
    }
    @objc private func entered(_ sender:NSTextField) {
        if let v=Double(sender.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)),v.isFinite {apply(v)}
        sender.stringValue=String(format:"%.2f",source.doubleValue)
    }
    func sync() {
        let n=(source.doubleValue-source.minValue)/max(0.00001,source.maxValue-source.minValue)
        track.normalized=min(1,max(0,n))
        field.isEnabled=source.isEnabled
        if field.currentEditor()==nil {
            let value=String(format:"%.2f",source.doubleValue)
            if field.stringValue != value {field.stringValue=value}
        }
    }
}

private final class LiveXYSurface:NSView {
    override var isFlipped:Bool {true}
    var x:Double=0.5
    var y:Double=0.5
    var xName="Speed"
    var yName="Turbulence"
    var xValue="0.00"
    var yValue="0.00"
    var onMove:((Double,Double)->Void)?
    private func text(_ title:String,rect:NSRect,align:NSTextAlignment) {
        let p=NSMutableParagraphStyle();p.alignment=align
        (title as NSString).draw(in:rect,withAttributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:13,weight:.medium),.foregroundColor:liveMuted,.paragraphStyle:p])
    }
    private var plot:NSRect {bounds.insetBy(dx:16,dy:29)}
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        livePadColor.setFill()
        NSBezierPath(roundedRect:bounds,xRadius:12,yRadius:12).fill()
        let p=plot
        if p.width<1 || p.height<1 {return}
        liveAccent.withAlphaComponent(0.09).setFill()
        NSBezierPath(rect:p).fill()
        let grid=NSBezierPath()
        grid.lineWidth=1
        for i in 0...8 {
            let f=CGFloat(i)/8
            grid.move(to:NSPoint(x:p.minX+f*p.width,y:p.minY));grid.line(to:NSPoint(x:p.minX+f*p.width,y:p.maxY))
            grid.move(to:NSPoint(x:p.minX,y:p.minY+f*p.height));grid.line(to:NSPoint(x:p.maxX,y:p.minY+f*p.height))
        }
        NSColor(white:1,alpha:0.10).setStroke();grid.stroke()
        let point=NSPoint(x:p.minX+CGFloat(x)*p.width,y:p.maxY-CGFloat(y)*p.height)
        let cross=NSBezierPath()
        cross.lineWidth=1.5
        cross.move(to:NSPoint(x:p.minX,y:point.y));cross.line(to:NSPoint(x:p.maxX,y:point.y))
        cross.move(to:NSPoint(x:point.x,y:p.minY));cross.line(to:NSPoint(x:point.x,y:p.maxY))
        liveAccent.withAlphaComponent(0.75).setStroke();cross.stroke()
        liveAccent.withAlphaComponent(0.20).setFill()
        NSBezierPath(ovalIn:NSRect(x:point.x-19,y:point.y-19,width:38,height:38)).fill()
        liveAccent.setFill()
        NSBezierPath(ovalIn:NSRect(x:point.x-8,y:point.y-8,width:16,height:16)).fill()
        text(yName+"  "+yValue,rect:NSRect(x:16,y:7,width:bounds.width-32,height:20),align:.left)
        text(xName+"  "+xValue,rect:NSRect(x:16,y:bounds.height-23,width:bounds.width-32,height:20),align:.right)
    }
    func setReadout(x:Double,y:Double,xName:String,yName:String,xValue:String,yValue:String) {
        if abs(self.x-x)<0.0001 && abs(self.y-y)<0.0001 && self.xName==xName && self.yName==yName && self.xValue==xValue && self.yValue==yValue {return}
        self.x=x;self.y=y;self.xName=xName;self.yName=yName;self.xValue=xValue;self.yValue=yValue
        needsDisplay=true
    }
    private func move(_ event:NSEvent) {
        let p=plot
        if p.width<=0 || p.height<=0 {return}
        let pos=convert(event.locationInWindow,from:nil)
        x=Double(max(0,min(1,(pos.x-p.minX)/p.width)))
        y=Double(max(0,min(1,(p.maxY-pos.y)/p.height)))
        onMove?(x,y);needsDisplay=true
    }
    override func mouseDown(with event:NSEvent) {_=window?.makeFirstResponder(nil);move(event)}
    override func mouseDragged(with event:NSEvent) {move(event)}
}

private final class LiveMeters:NSView {
    override var isFlipped:Bool {true}
    private var levels=[Float](repeating:0,count:4)
    func setLevels(_ v:(Float,Float,Float,Float)) {
        let next=[v.0,v.1,v.2,v.3]
        if zip(levels,next).contains(where:{abs($0.0-$0.1)>0.005}) {levels=next;needsDisplay=true}
    }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        let labels=["LEVEL","BASS","MID","HIGH"]
        let row=bounds.height/4
        for i in 0..<4 {
            let y=CGFloat(i)*row
            (labels[i] as NSString).draw(in:NSRect(x:0,y:y+5,width:64,height:19),withAttributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:13,weight:.medium),.foregroundColor:liveMuted])
            let track=NSRect(x:66,y:y+6,width:max(1,bounds.width-66),height:max(5,row-11))
            livePadColor.setFill();NSBezierPath(roundedRect:track,xRadius:4,yRadius:4).fill()
            let fraction=CGFloat(max(0,min(1,levels[i])))
            let fill=NSRect(x:track.minX,y:track.minY,width:track.width*fraction,height:track.height)
            if fill.width>0.5 {
                (i==0 ? liveAccent : liveAccent.withAlphaComponent(0.67)).setFill()
                NSBezierPath(roundedRect:fill,xRadius:min(4,fill.width/2),yRadius:4).fill()
            }
        }
    }
}
private final class LivePopup:NSPopUpButton {
    let source:NSPopUpButton
    init(source:NSPopUpButton) {
        self.source=source
        super.init(frame:.zero,pullsDown:false)
        controlSize = .large
        font=NSFont.systemFont(ofSize:17,weight:.medium)
        target=self;action=#selector(picked(_:))
        sync()
    }
    required init?(coder:NSCoder) {fatalError("Programmatic UI")}
    @objc private func picked(_ sender:NSPopUpButton) {
        guard indexOfSelectedItem>=0,indexOfSelectedItem<source.numberOfItems else {return}
        let selectedIndex=indexOfSelectedItem
        _=window?.makeFirstResponder(nil)
        source.selectItem(at:selectedIndex);fireControl(source)
    }
    func sync() {
        if itemTitles != source.itemTitles {removeAllItems();addItems(withTitles:source.itemTitles)}
        if source.indexOfSelectedItem>=0 && indexOfSelectedItem != source.indexOfSelectedItem {selectItem(at:source.indexOfSelectedItem)}
        isEnabled=source.isEnabled
    }
}
private final class LiveEntry:NSView {
    override var isFlipped:Bool {true}
    let source:NSTextField
    let caption:NSTextField
    let value=NSTextField(string:"")
    init(_ title:String,source:NSTextField) {
        self.source=source;caption=liveLabel(title,15,.semibold)
        super.init(frame:.zero)
        value.font=NSFont.monospacedDigitSystemFont(ofSize:24,weight:.medium)
        value.alignment = .center
        value.textColor = .white;value.backgroundColor=livePadColor
        value.isBezeled=true;value.bezelStyle = .roundedBezel
        value.target=self;value.action=#selector(entered(_:))
        (value.cell as? NSTextFieldCell)?.sendsActionOnEndEditing=true
        addSubview(caption);addSubview(value);sync()
    }
    required init?(coder:NSCoder) {fatalError("Programmatic UI")}
    override func layout() {
        super.layout()
        caption.frame=NSRect(x:0,y:0,width:bounds.width,height:23)
        value.frame=NSRect(x:0,y:27,width:bounds.width,height:max(28,bounds.height-27))
    }
    @objc private func entered(_ sender:NSTextField) {source.stringValue=sender.stringValue;fireControl(source)}
    func sync() {if value.currentEditor()==nil && value.stringValue != source.stringValue {value.stringValue=source.stringValue};value.isEnabled=source.isEnabled}
}
private final class LiveColorField:NSView {
    override var isFlipped:Bool {true}
    let source:NSColorWell
    let caption:NSTextField
    let well=NSColorWell(frame:.zero)
    init(_ title:String,source:NSColorWell) {
        self.source=source;caption=liveLabel(title,16,.semibold)
        super.init(frame:.zero)
        well.target=self;well.action=#selector(changed(_:))
        addSubview(caption);addSubview(well);sync()
    }
    required init?(coder:NSCoder) {fatalError("Programmatic UI")}
    override func layout() {
        super.layout()
        caption.frame=NSRect(x:0,y:8,width:bounds.width*0.58,height:24)
        well.frame=NSRect(x:bounds.width*0.60,y:0,width:bounds.width*0.40,height:bounds.height)
    }
    @objc private func changed(_ sender:NSColorWell) {source.color=sender.color;fireControl(source)}
    func sync() {if !well.color.isEqual(source.color) {well.color=source.color}}
}
private final class LiveCard:NSView {
    override var isFlipped:Bool {true}
    let caption:NSTextField
    private var rows:[([NSView],CGFloat)]=[]
    init(_ title:String) {
        caption=liveLabel(title,20,.semibold)
        super.init(frame:.zero)
        wantsLayer=true;layer?.cornerRadius=18
        layer?.backgroundColor=liveCardColor.cgColor
        layer?.borderWidth=1;layer?.borderColor=NSColor(white:1,alpha:0.07).cgColor
        addSubview(caption)
    }
    required init?(coder:NSCoder) {fatalError("Programmatic UI")}
    @discardableResult func row(_ views:[NSView],_ height:CGFloat=55)->LiveCard {
        rows.append((views,height))
        for view in views {addSubview(view)}
        return self
    }
    var naturalHeight:CGFloat {52+rows.reduce(CGFloat(0)){$0+$1.1+9}+7}
    func arrange() {
        caption.frame=NSRect(x:16,y:15,width:max(0,bounds.width-32),height:28)
        var y:CGFloat=52
        for (views,height) in rows {
            let count=max(1,views.count)
            let w=max(1,(bounds.width-32-CGFloat(count-1)*8)/CGFloat(count))
            for (index,view) in views.enumerated() {
                let frame=NSRect(x:16+CGFloat(index)*(w+8),y:y,width:w,height:height)
                if view.frame != frame {view.frame=frame;view.needsLayout=true;view.needsDisplay=true}
            }
            y+=height+9
        }
    }
    override func layout() {super.layout();arrange()}
}

private final class TimelineDivider:NSView {
    var onResize:((CGFloat,Bool)->Void)?
    private var initialY:CGFloat=0
    override func resetCursorRects() {
        addCursorRect(bounds,cursor:.resizeUpDown)
    }
    override func draw(_ dirtyRect:NSRect) {
        liveCardColor.setFill();NSBezierPath(rect:bounds).fill()
        let grip=NSRect(x:(bounds.width-62)/2,y:(bounds.height-3)/2,width:62,height:3)
        liveMuted.withAlphaComponent(0.65).setFill()
        NSBezierPath(roundedRect:grip,xRadius:1.5,yRadius:1.5).fill()
    }
    override func mouseDown(with event:NSEvent) {
        initialY=event.locationInWindow.y;onResize?(0,true)
    }
    override func mouseDragged(with event:NSEvent) {
        onResize?(event.locationInWindow.y-initialY,false)
    }
}

private final class LiveConsole:NSView {
    override var isFlipped:Bool {true}
    private weak var c:Controls?
    private var tabs:[LivePadButton]=[]
    private var pages:[[LiveCard]]=[]
    private var refreshers:[()->Void]=[]
    private var activePage=0
    private var timer:Timer?
    private let header=liveLabel("LIVE UI",26,.bold)
    private let status=liveLabel("",16,.medium)
    private let scroller=NSScrollView(frame:.zero)
    private let timelineDivider=TimelineDivider(frame:.zero)
    private let exportActivityView=ExportActivityView(frame:.zero)
    private var timelineDock:NSView?
    private var requestedDockHeight:CGFloat=380
    private var resizeOrigin:CGFloat=380
    private(set) var recordingDockVisible=false
    private var actualDockHeight:CGFloat=0
    private let document=LiveFlippedView(frame:.zero)
    private let attach=LivePadButton("Reattach")
    private let fullscreen=LivePadButton("Full screen")
    private let hide=LivePadButton("Hide UI")
    private let snapshot=LivePadButton("PNG",titleSize:15)
    private let record=LivePadButton("Recording",tint:NSColor(deviceRed:1,green:0.30,blue:0.35,alpha:1))
    private var xyMode=0
    private let xy=LiveXYSurface(frame:.zero)
    private var bank=0
    private var lastSelectedPreset = -2
    private var bankPads:[LivePadButton]=[]
    private var bankImages:[NSImage?]=Array(repeating:nil,count:8)
    private let bankLabel=liveLabel("",14,.medium)
    init(frame:NSRect,controls:Controls) {
        c=controls
        super.init(frame:frame)
        wantsLayer=true;layer?.backgroundColor=liveBackground.cgColor
        appearance=NSAppearance(named:.darkAqua)
        status.textColor=liveMuted
        addSubview(header);addSubview(status)
        addSubview(exportActivityView)
        exportActivityView.onDismiss={ [weak controls] in controls?.dismissExportActivity() }
        attach.onTap={ [weak controls] _ in controls?.toggleDetached(nil) }
        fullscreen.onTap={ [weak controls] _ in controls?.toggleControlFullScreen(nil) }
        hide.onTap={ [weak controls] _ in controls?.toggleUI(nil) }
        record.onTap={ [weak controls] _ in controls?.showRecording(nil) }
        snapshot.onTap={ [weak controls] _ in controls?.saveSnapshot(nil) }
        snapshot.toolTip="Save PNG snapshot (⌘⇧S)"
        addSubview(attach);addSubview(fullscreen);addSubview(hide);addSubview(record);addSubview(snapshot)
        for (i,name) in ["Perform","Colour","3D / Glass","Inputs","Post FX","Export"].enumerated() {
            let b=LivePadButton(name)
            b.onTap={ [weak self] _ in self?.showPage(i) }
            tabs.append(b);addSubview(b)
        }
        scroller.drawsBackground=false;scroller.borderType = .noBorder
        scroller.hasVerticalScroller=true;scroller.scrollerStyle = .overlay
        scroller.documentView=document
        addSubview(scroller)
        timelineDivider.isHidden=true;timelineDivider.toolTip="Drag to resize the timeline"
        timelineDivider.onResize={ [weak self] delta,begin in
            guard let self=self else {return}
            if begin {self.resizeOrigin=self.actualDockHeight;return}
            self.requestedDockHeight=max(302,self.resizeOrigin+delta)
            self.needsLayout=true;self.layoutSubtreeIfNeeded()
        }
        addSubview(timelineDivider)
        build(controls)
        showPage(0)
        let tick=Timer(timeInterval:0.10,repeats:true){ [weak self] _ in
            guard let self=self,self.window?.isVisible==true else {return}
            self.refresh()
        }
        RunLoop.main.add(tick,forMode:.common)
        timer=tick
    }
    required init?(coder:NSCoder) {fatalError("Programmatic UI")}
    deinit {timer?.invalidate()}
    override func setFrameSize(_ newSize:NSSize) {
        super.setFrameSize(newSize)
        needsLayout=true
    }
    override func layout() {
        super.layout()
        let w=bounds.width
        let actions=[snapshot,record,attach,fullscreen,hide]
        let count=CGFloat(actions.count)
        let bw=min(118,max(65,(w-196)/count))
        let left=w-22-count*bw-(count-1)*8
        header.frame=NSRect(x:22,y:11,width:max(100,left-34),height:34)
        status.frame=NSRect(x:24,y:44,width:max(100,left-36),height:23)
        for (i,b) in actions.enumerated() {
            b.frame=NSRect(x:w-22-CGFloat(actions.count-i)*bw-CGFloat(actions.count-1-i)*8,y:18,width:bw,height:46)
        }
        let activityHeight:CGFloat=exportActivityView.isHidden ? 0 : ExportActivityView.height+8
        if !exportActivityView.isHidden {
            exportActivityView.frame=NSRect(x:22,y:74,width:max(1,w-44),height:ExportActivityView.height)
        }
        let tw=max(1,(w-44-CGFloat(tabs.count-1)*8)/CGFloat(max(1,tabs.count)))
        for (i,b) in tabs.enumerated() {b.frame=NSRect(x:22+CGFloat(i)*(tw+8),y:82+activityHeight,width:tw,height:48)}
        let contentTop=142+activityHeight
        let available=max(0,bounds.height-contentTop)
        if recordingDockVisible,let dock=timelineDock {
            // Leave useful space above the divider even on a laptop display.
            let dividerHeight:CGFloat=12
            let reservedControls:CGFloat=exportActivityView.isHidden ? 118 : 64
            let maxDock=max(0,available-reservedControls-dividerHeight)
            actualDockHeight=min(maxDock,max(302,requestedDockHeight))
            let controlsHeight=max(1,available-actualDockHeight-dividerHeight)
            scroller.frame=NSRect(x:0,y:contentTop,width:w,height:controlsHeight)
            timelineDivider.frame=NSRect(x:0,y:contentTop+controlsHeight,width:w,height:dividerHeight)
            dock.frame=NSRect(x:0,y:timelineDivider.frame.maxY,width:w,height:actualDockHeight)
            dock.needsLayout=true
        } else {
            actualDockHeight=0
            scroller.frame=NSRect(x:0,y:contentTop,width:w,height:max(1,available))
        }
        arrangeCards()
    }
    func setRecordingDock(_ view:NSView?,visible:Bool) {
        if let v=view {
            if timelineDock !== v {releaseRecordingDock();timelineDock=v}
            if v.superview !== self {v.removeFromSuperview();addSubview(v)}
            v.autoresizingMask=[]
        }
        recordingDockVisible=visible && timelineDock != nil
        timelineDock?.isHidden = !recordingDockVisible
        timelineDivider.isHidden = !recordingDockVisible
        needsLayout=true;layoutSubtreeIfNeeded()
        refresh()
    }
    func releaseRecordingDock() {
        if let dock=timelineDock,dock.superview === self {dock.removeFromSuperview()}
        timelineDock=nil;recordingDockVisible=false;timelineDivider.isHidden=true
        needsLayout=true;layoutSubtreeIfNeeded()
    }
    private func arrangeCards() {
        guard pages.indices.contains(activePage) else {return}
        let width=max(1,scroller.contentSize.width)
        let columns=width>=1320 ? 4 : (width>=1120 ? 3 : (width>=680 ? 2 : 1))
        let gutter:CGFloat=16,margin:CGFloat=22
        let cardWidth=max(1,(width-margin*2-gutter*CGFloat(columns-1))/CGFloat(columns))
        let cards=pages[activePage]
        // Pack cards into a responsive grid with equal-width, independently sized
        // sections. Read left-to-right; no scaling or clipping of the controls.
        var y:CGFloat=6
        for start in stride(from:0,to:cards.count,by:columns) {
            var rowHeight:CGFloat=0
            for i in start..<min(cards.count,start+columns) {
                let card=cards[i]
                let h=card.naturalHeight
                card.frame=NSRect(x:margin+CGFloat(i-start)*(cardWidth+gutter),y:y,width:cardWidth,height:h)
                card.arrange()
                rowHeight=max(rowHeight,h)
            }
            y+=rowHeight+gutter
        }
        let newSize=NSSize(width:width,height:max(y,scroller.contentSize.height))
        if document.frame.size != newSize {document.setFrameSize(newSize)}
    }
    private func showPage(_ page:Int) {
        guard pages.indices.contains(page) else {return}
        for v in document.subviews {v.removeFromSuperview()}
        activePage=page
        for card in pages[page] {document.addSubview(card)}
        for (i,button) in tabs.enumerated() {button.present(["Perform","Colour","3D / Glass","Inputs","Post FX","Export"][i],selected:i==page)}
        needsLayout=true;layoutSubtreeIfNeeded()
        arrangeCards()
        scroller.contentView.scroll(to:.zero)
        scroller.reflectScrolledClipView(scroller.contentView)
        refresh()
    }
    func refreshExportActivity() {
        if exportActivityView.update(c?.exportActivity) {
            needsLayout=true;layoutSubtreeIfNeeded()
        }
    }
    private func refresh() {
        guard let c=c else {return}
        refreshExportActivity()
        let mode=max(0,min(c.effects.count-1,c.effectPopup.indexOfSelectedItem))
        let recordingStatus=c.recorder.armed ? "  /  REC ARMED" : (c.recorder.running ? "  /  PLAYBACK" : "")
        let dimensions=c.renderer.snapshotSize.map{"  /  "+$0.description} ?? ""
        let text=c.effects[mode]+"  /  "+(["PROCEDURAL","VIDEO","CAMERA"][max(0,min(2,c.renderer.visualKind))])+dimensions+(c.exporting ? "  /  EXPORTING" : recordingStatus)
        let visibleStatus=c.snapshotNotice ?? text
        if status.stringValue != visibleStatus {status.stringValue=visibleStatus}
        status.toolTip=visibleStatus
        snapshot.present(c.snapshotBusy ? "Saving…" : "PNG",enabled:!c.snapshotBusy && !c.exporting)
        snapshot.toolTip="Save PNG (⌘⇧S) · "+c.snapshotDescription
        fullscreen.present(window?.styleMask.contains(.fullScreen)==true ? "Exit full screen" : "Full screen")
        let timelineTitle=c.timelineIsFloating ? "Timeline" : (recordingDockVisible ? "Timeline −" : "Timeline +")
        record.present(c.recorder.armed ? "● Armed" : timelineTitle,selected:recordingDockVisible || c.recorder.armed || c.floatingTimelineVisible)
        record.toolTip=c.timelineIsFloating ? "Show the timeline on its own display" : "Show or hide the docked recording timeline"
        for update in refreshers {update()}
        updateXY()
        refreshBank()
    }
    private func fader(_ name:String,_ source:NSSlider)->LiveFader {
        let v=LiveFader(name,source:source);refreshers.append {v.sync()};return v
    }
    private func popup(_ source:NSPopUpButton)->LivePopup {
        let v=LivePopup(source:source);refreshers.append {v.sync()};return v
    }
    private func entry(_ name:String,_ source:NSTextField)->LiveEntry {
        let v=LiveEntry(name,source:source);refreshers.append {v.sync()};return v
    }
    private func colorField(_ name:String,_ source:NSColorWell)->LiveColorField {
        let v=LiveColorField(name,source:source);refreshers.append {v.sync()};return v
    }
    private func toggle(_ title:String,_ source:NSButton)->LivePadButton {
        let b=LivePadButton(title,onTap:{ _ in
            guard source.isEnabled else {return}
            source.state=source.state == .on ? .off : .on
            fireControl(source)
        })
        refreshers.append {b.present(title,selected:source.state == .on,enabled:source.isEnabled)}
        return b
    }
    private func command(_ title:String,_ source:NSButton,active:@escaping ()->Bool={false},dynamicTitle:(()->String)?=nil,prominent:Bool=false,tint:NSColor=liveAccent)->LivePadButton {
        let b=LivePadButton(title,tint:tint,titleSize:prominent ? 18 : 16,prominent:prominent,onTap:{_ in if source.isEnabled {fireControl(source)}})
        refreshers.append {b.present(dynamicTitle?() ?? title,selected:active(),enabled:source.isEnabled)}
        return b
    }
    private func mirroredText(_ source:NSTextField)->NSTextField {
        let v=liveLabel("",14,.medium);v.textColor=liveMuted
        refreshers.append {if v.stringValue != source.stringValue {v.stringValue=source.stringValue}}
        return v
    }
    private func meters(_ controls:Controls)->LiveMeters {
        let v=LiveMeters(frame:.zero)
        refreshers.append { [weak controls] in
            guard let c=controls else {return}
            if c.renderer.microphoneEnabled {v.setLevels(c.renderer.capture.bands())}
            else if c.renderer.audioIsPlaying,let a=c.renderer.audioAnalysis {v.setLevels(a.at(c.renderer.audioTime))}
            else {v.setLevels((0,0,0,0))}
        }
        return v
    }
    private func select(_ names:[String],source:NSPopUpButton)->[LivePadButton] {
        return names.enumerated().map { i,name in
            let b=LivePadButton(name,onTap:{_ in
                guard i<source.numberOfItems,source.isEnabled else {return}
                source.selectItem(at:i);fireControl(source)
            })
            refreshers.append {b.present(name,selected:source.indexOfSelectedItem==i,enabled:source.isEnabled && i<source.numberOfItems)}
            return b
        }
    }
    private func huePads(_ controls:Controls)->[[LivePadButton]] {
        let colors:[(String,Double,NSColor)]=[
            ("Original",0,liveAccent),
            ("+60°",1.0/6.0,NSColor.systemOrange),
            ("+120°",1.0/3.0,NSColor.systemPink),
            ("180°",0.5,NSColor.systemPurple),
            ("−120°",-1.0/3.0,NSColor.systemBlue),
            ("−60°",-1.0/6.0,NSColor.systemGreen)]
        let slider=controls.postSliders[2]
        let buttons=colors.map { name,value,tint -> LivePadButton in
            let b=LivePadButton(name,tint:tint,swatch:true,onTap:{_ in slider.doubleValue=value;fireControl(slider)})
            refreshers.append {b.present(name,selected:abs(slider.doubleValue-value)<0.005)}
            return b
        }
        return [Array(buttons[0..<3]),Array(buttons[3..<6])]
    }
    private func resetColour(_ controls:Controls) {
        let defaults:[Double]=[0,1,0,1,0,0,1,12,0,1]
        for (i,v) in defaults.enumerated() {controls.postSliders[i].doubleValue=v}
        controls.halftoneToggle.state = .off;controls.halftoneGainSlider.doubleValue=1
        controls.postChanged(nil)
    }
    private func xySliders()->(NSSlider,NSSlider,String,String)? {
        guard let c=c else {return nil}
        switch xyMode {
        case 1:return (c.postSliders[2],c.postSliders[1],"Hue","Saturation")
        case 2:return (c.sliders[2],c.postSliders[0],"Scale","Exposure")
        case 3:return (c.postSliders[10],c.postSliders[3],"Audio response","Contrast")
        default:return (c.sliders[0],c.sliders[1],"Speed","Turbulence")
        }
    }
    private func updateXY() {
        guard let (a,b,an,bn)=xySliders() else {return}
        func normalized(_ slider:NSSlider)->Double {min(1,max(0,(slider.doubleValue-slider.minValue)/max(0.00001,slider.maxValue-slider.minValue)))}
        xy.setReadout(x:normalized(a),y:normalized(b),xName:an,yName:bn,xValue:String(format:"%.2f",a.doubleValue),yValue:String(format:"%.2f",b.doubleValue))
    }
    private func moveXY(_ x:Double,_ y:Double) {
        guard let c=c,let (a,b,_,_)=xySliders() else {return}
        a.doubleValue=a.minValue+(a.maxValue-a.minValue)*x
        b.doubleValue=b.minValue+(b.maxValue-b.minValue)*y
        if xyMode==0 {
            c.updateValue(0);c.updateValue(1);c.applyLive()
        } else if xyMode==2 {
            c.updateValue(2);c.applyLive();c.postChanged(nil)
        } else {c.postChanged(nil)}
        updateXY()
    }
    private func refreshBank() {
        guard let c=c else {return}
        let selected=c.presetPopup.indexOfSelectedItem-1
        if selected != lastSelectedPreset {
            if c.presets.indices.contains(selected) {bank=selected/8}
            lastSelectedPreset=selected
        }
        let count=max(1,(c.presets.count+7)/8)
        bank=max(0,min(count-1,bank))
        bankLabel.stringValue="Bank \(bank+1) / \(count)  ·  \(c.presets.count) presets"
        for i in bankPads.indices {
            let index=bank*8+i,b=bankPads[i]
            if c.presets.indices.contains(index) {
                let name=c.presets[index].name
                b.present(name,selected:index==selected)
                let source=c.presetPopup.item(at:index+1)?.image
                if bankImages[i] !== source {
                    bankImages[i]=source
                    if let pic=source?.copy() as? NSImage {pic.size=NSSize(width:48,height:27);b.image=pic}
                    else {b.image=nil}
                }
                b.toolTip=name
            } else {
                b.present("Empty",enabled:false)
                bankImages[i]=nil;b.image=nil;b.toolTip=nil
            }
        }
    }
    private func halftoneCard(_ c:Controls,detailed:Bool)->LiveCard {
        let card=LiveCard("Halftone / X–Y")
        let enable=LivePadButton("Halftone OFF",onTap:{[weak c] _ in
            guard let c=c else {return}
            c.halftoneToggle.state=c.halftoneToggle.state == .on ? .off : .on
            c.postChanged(nil)
        })
        refreshers.append {enable.present(c.halftoneToggle.state == .on ? "Halftone ON" : "Halftone OFF",selected:c.halftoneToggle.state == .on)}
        card.row([enable,toggle("Offset grid",c.gridToggle)],53)
        let shapes=select(["Dot","Square","Diamond","Triangle","Cross","Plus","Star","ASCII"],source:c.shapePopup)
        card.row(Array(shapes[0..<3]),48).row(Array(shapes[3..<6]),48).row(Array(shapes[6..<8]),48)
        let pad=LiveXYSurface(frame:.zero)
        pad.toolTip="X: cell pitch. Y: luminance-to-mark gain. Enable or bypass halftone independently."
        let size=c.postSliders[7],gain=c.halftoneGainSlider
        let update={ [weak pad] in
            guard let pad=pad else {return}
            let x=(size.doubleValue-size.minValue)/max(0.001,size.maxValue-size.minValue)
            let y=(gain.doubleValue-gain.minValue)/max(0.001,gain.maxValue-gain.minValue)
            pad.setReadout(x:min(1,max(0,x)),y:min(1,max(0,y)),xName:"Cell pitch",yName:"Ink gain",
                           xValue:String(format:"%.1f",size.doubleValue),yValue:String(format:"%.2f",gain.doubleValue))
        }
        pad.onMove={ [weak c] x,y in
            guard let c=c else {return}
            size.doubleValue=size.minValue+(size.maxValue-size.minValue)*x
            gain.doubleValue=gain.minValue+(gain.maxValue-gain.minValue)*y
            c.postChanged(nil)
            update()
        }
        refreshers.append(update)
        card.row([pad],detailed ? 250 : 221)
        if detailed {
            card.row([fader("Cell pitch",size)],66).row([fader("Ink gain",gain)],66)
        }
        return card
    }
    private func fxPad(_ c:Controls,index:Int,title:String)->LivePadButton {
        let b=LivePadButton(title,onTap:{[weak c] _ in c?.toggleFX(index)})
        refreshers.append { [weak c] in
            guard let c=c else {return}
            let amount=c.fxSliders[index].doubleValue
            b.present(title,selected:amount>0.0001)
            let tip=postFXNames[index]+" · "+String(Int((amount*100).rounded()))+"%"
            if b.toolTip != tip {b.toolTip=tip}
        }
        return b
    }
    private func fxRackControls(_ c:Controls)->[LivePadButton] {
        let master=LivePadButton("Post FX ON",onTap:{[weak c] _ in
            guard let c=c else {return}
            c.fxMasterToggle.state=c.fxMasterToggle.state == .on ? .off : .on
            c.fxChanged(nil)
        })
        refreshers.append { [weak c] in
            guard let c=c else {return}
            let enabled=c.fxMasterToggle.state == .on
            master.present(enabled ? "FX rack ON" : "FX bypass",selected:enabled)
        }
        let clear=LivePadButton("Clear FX",onTap:{[weak c] b in c?.clearFX(b)})
        return [master,clear]
    }
    private func quickPostFX(_ c:Controls)->LiveCard {
        let card=LiveCard("Post FX pads")
        card.row(fxRackControls(c),50)
        let names=["Chroma","Lens","Prism","Bloom","Colorama","Emboss","Solar","Chrome","Contour","Poster","Slit","Feedback","Sort","Echo"]
        let buttons=names.enumerated().map{fxPad(c,index:$0.offset,title:$0.element)}
        for start in stride(from:0,to:buttons.count,by:3) {card.row(Array(buttons[start..<min(start+3,buttons.count)]),49)}
        let count=liveLabel("0 active",14,.medium)
        count.textColor=liveMuted;card.row([count],24)
        refreshers.append { [weak c] in
            guard let c=c else {return}
            let active=c.renderer.postFX.activeEffects.count
            let text=c.renderer.postFX.enabled ? "\(active) active · fixed stack order" : "Bypassed · amounts retained"
            if count.stringValue != text {count.stringValue=text}
        }
        return card
    }
    private func detailedFX(_ c:Controls,title:String,indices:[Int])->LiveCard {
        let card=LiveCard(title)
        for i in indices {
            card.row([fxPad(c,index:i,title:postFXNames[i])],48)
            card.row([fader("Intensity",c.fxSliders[i])],66)
        }
        return card
    }

    private func build(_ c:Controls) {
        // PERFORM — the primary stage workspace.
        let effects=LiveCard("Effects")
        let short=["Fluid","Swirl","Waves","Fractal","Tunnel","Kaleido","Plasma","Vortex","Fire"]
        let effectPads=short.enumerated().map { i,name -> LivePadButton in
            let b=LivePadButton(name,onTap:{ [weak c] _ in c?.selectEffectByKeyboard(i) })
            refreshers.append {b.present(name,selected:c.effectPopup.indexOfSelectedItem==i)}
            b.toolTip=c.effects[i]+" · "+String(i+1)
            return b
        }
        for i in 0..<3 {effects.row(Array(effectPads[i*3..<i*3+3]),65)}
        effects.row([fader("Transition · seconds",c.transitionSlider)],66)
        let touch=LiveCard("X / Y pad")
        let mapping=["Motion","Colour","Scale / light","Audio"]
        let mapPads=mapping.enumerated().map { i,name -> LivePadButton in
            let b=LivePadButton(name,onTap:{ [weak self] _ in self?.xyMode=i;self?.updateXY() })
            refreshers.append { [weak self] in b.present(name,selected:self?.xyMode==i) }
            return b
        }
        touch.row(Array(mapPads[0..<2]),44).row(Array(mapPads[2..<4]),44).row([xy],251)
        xy.onMove={ [weak self] x,y in self?.moveXY(x,y) }
        let motion=LiveCard("Motion")
        for (i,name) in ["Speed","Turbulence","Scale"].enumerated() {motion.row([fader(name,c.sliders[i])],66)}
        motion.row([fader("Audio reactivity",c.postSliders[10])],66)
        motion.row([toggle("Pointer influence",c.pointerToggle)],48)

        let color=LiveCard("Quick colour")
        for row in huePads(c) {color.row(row,55)}
        let mono=LivePadButton("Monochrome",onTap:{_ in c.postSliders[1].doubleValue=0;c.postChanged(nil)})
        let vivid=LivePadButton("Vivid",onTap:{_ in c.postSliders[1].doubleValue=1.8;c.postChanged(nil)})
        refreshers.append {mono.present("Monochrome",selected:c.postSliders[1].doubleValue<0.01);vivid.present("Vivid",selected:abs(c.postSliders[1].doubleValue-1.8)<0.01)}
        color.row([mono,vivid],51).row([fader("Hue",c.postSliders[2])],66).row([fader("Exposure",c.postSliders[0])],66)
        let presets=LiveCard("Preset pads")
        bankLabel.textColor=liveMuted
        presets.row([bankLabel],22)
        for i in 0..<8 {
            bankPads.append(LivePadButton("Empty",onTap:{ [weak self] _ in
                guard let self=self,let c=self.c else {return}
                let index=self.bank*8+i
                guard c.presets.indices.contains(index) else {return}
                c.presetPopup.selectItem(at:index+1);c.loadPreset(c.presetPopup);self.refreshBank()
            }))
        }
        for i in 0..<4 {presets.row(Array(bankPads[i*2..<i*2+2]),53)}
        let previous=LivePadButton("◀ Bank",onTap:{[weak self] _ in
            guard let self=self else {return};self.bank -= 1;self.refreshBank()
        })
        let next=LivePadButton("Bank ▶",onTap:{[weak self] _ in
            guard let self=self else {return};self.bank += 1;self.refreshBank()
        })
        refreshers.append { [weak self,weak c] in
            guard let self=self,let c=c else {return}
            previous.present("◀ Bank",enabled:self.bank>0)
            next.present("Bank ▶",enabled:self.bank<(max(1,(c.presets.count+7)/8)-1))
        }
        presets.row([previous,next],45)
        presets.row([LivePadButton("Save preset",onTap:{[weak c] b in c?.savePreset(b)}),LivePadButton("Delete",onTap:{[weak c] b in c?.deletePreset(b)})],45)

        let inputs=LiveCard("Live inputs")
        inputs.row([command("Camera",c.cameraButton,active:{c.renderer.cameraEnabled},dynamicTitle:{c.renderer.cameraEnabled ? "Camera ON" : "Start camera"}),
                    command("Microphone",c.microphoneButton,active:{c.renderer.microphoneEnabled},dynamicTitle:{c.renderer.microphoneEnabled ? "Mic ON" : "Start mic"})],56)
        inputs.row([LivePadButton("Load audio",onTap:{[weak c] b in c?.selectAudio(b)}),command("Play / pause",c.audioPlayButton,active:{c.renderer.audioIsPlaying},dynamicTitle:{c.renderer.audioIsPlaying ? "Ⅱ Pause" : "▶ Play"},prominent:true,tint:livePlayTint)],56)
        inputs.row([popup(c.visualSourcePopup),command("Video file",c.videoFileButton)],48)
        inputs.row([toggle("Loop audio",c.audioLoopCheckbox),toggle("Video warp",c.cameraDistort)],46)
        inputs.row([toggle("Shader overlay",c.cameraOverlay),toggle("Loop video",c.videoLoopToggle)],46)
        inputs.row([fader("Visual blend",c.cameraMix)],58)
        inputs.row([mirroredText(c.videoPathLabel)],24)
        inputs.row([mirroredText(c.audioPathLabel)],22)
        inputs.row([meters(c)],112)
        inputs.row([mirroredText(c.captureStatus)],22)
        let halftone=halftoneCard(c,detailed:false)
        let quickFX=quickPostFX(c)
        pages.append([effects,touch,halftone,quickFX,motion,color,presets,inputs])

        // COLOUR / POST PROCESSING
        let grade=LiveCard("Colour grade")
        for (i,name) in ["Exposure","Saturation","Hue rotation","Contrast"].enumerated() {grade.row([fader(name,c.postSliders[i])],66)}
        grade.row([LivePadButton("Reset colour / raster",onTap:{[weak self,weak c] _ in if let c=c {self?.resetColour(c)}})],49)
        let tone=LiveCard("Range & detail")
        for (i,name) in [(8,"Black point"),(9,"White point"),(4,"Threshold"),(5,"Sharpness")] {tone.row([fader(name,c.postSliders[i])],66)}
        let raster=halftoneCard(c,detailed:true)
        let pixels=LiveCard("Pixelation")
        pixels.row([fader("Pixelation size",c.postSliders[6])],66)
        let palette=LiveCard("Hue shifts")
        for row in huePads(c) {palette.row(row,63)}
        palette.row([fader("Saturation",c.postSliders[1])],66).row([fader("Audio reactivity",c.postSliders[10])],66)
        palette.row([toggle("Pointer influence",c.pointerToggle)],48)
        pages.append([grade,tone,raster,palette,pixels])

        // 3D / SURFACE
        let geometry=LiveCard("Geometry type")
        let geometryPads=select(["Off","Points","Voxels","Mesh","Columns","Spheres","Ribbons"],source:c.geometryPopup)
        geometry.row(Array(geometryPads[0..<3]),61).row(Array(geometryPads[3..<6]),61).row([geometryPads[6]],54)
        geometry.row([fader("Grid density",c.geoSliders[0])],66)
        geometry.row([fader("Object size",c.geoSliders[2])],66)
        let camera=LiveCard("3D camera")
        for (i,name) in [(3,"Rotate X"),(4,"Rotate Y"),(5,"Rotate Z"),(6,"Orbit rate"),(7,"Zoom")] {camera.row([fader(name,c.geoSliders[i])],66)}
        let depth=LiveCard("Depth & background")
        depth.row([liveLabel("Depth source")],20).row([popup(c.depthPopup)],42)
        depth.row([fader("Depth",c.geoSliders[1])],66).row([fader("Audio depth",c.geoSliders[8])],66)
        depth.row([toggle("Invert depth",c.geoInvert)],48).row([colorField("Background",c.geoBackground)],50)
        let fluid=LiveCard("Liquid simulation")
        fluid.row([toggle("Liquid droplets",c.liquidToggle)],52)
        for (i,name) in [(0,"Gravity X"),(1,"Gravity Y"),(2,"Droplet density"),(3,"Droplet size")] {fluid.row([fader(name,c.liquidSliders[i])],66)}
        let trails=LiveCard("Fluid / glass")
        for (i,name) in [(4,"Viscosity"),(5,"Trail length"),(6,"Refraction"),(7,"Trail glow")] {trails.row([fader(name,c.liquidSliders[i])],66)}
        pages.append([geometry,camera,depth,fluid,trails])

        // INPUTS
        let video=LiveCard("Video input")
        video.row([liveLabel("Webcam device")],22).row([popup(c.cameraPopup)],44)
        video.row([command("Start camera",c.cameraButton,active:{c.renderer.cameraEnabled},dynamicTitle:{c.renderer.cameraEnabled ? "Stop camera" : "Start camera"})],64)
        video.row([popup(c.visualSourcePopup),command("Choose video",c.videoFileButton)],58)
        video.row([mirroredText(c.videoPathLabel)],24)
        video.row([toggle("Shader warp",c.cameraDistort),toggle("Shader overlay",c.cameraOverlay)],53)
        video.row([toggle("Mirror",c.cameraMirror),toggle("Loop video",c.videoLoopToggle)],53)
        video.row([fader("Distortion strength",c.cameraStrength)],66)
        video.row([fader("Visual blend",c.cameraMix)],66)
        video.row([mirroredText(c.captureStatus)],30)
        let mic=LiveCard("Microphone input")
        mic.row([liveLabel("Audio device")],22).row([popup(c.microphonePopup)],44)
        mic.row([command("Start mic",c.microphoneButton,active:{c.renderer.microphoneEnabled},dynamicTitle:{c.renderer.microphoneEnabled ? "Stop mic" : "Start mic"})],64)
        mic.row([meters(c)],128).row([fader("Audio reactivity",c.postSliders[10])],66)
        let file=LiveCard("Audio file")
        file.row([LivePadButton("Choose audio file",onTap:{[weak c] b in c?.selectAudio(b)})],60)
        file.row([mirroredText(c.audioPathLabel)],24)
        file.row([command("Play",c.audioPlayButton,active:{c.renderer.audioIsPlaying},dynamicTitle:{c.renderer.audioIsPlaying ? "Ⅱ Pause" : "▶ Play"},prominent:true,tint:livePlayTint)],64)
        file.row([toggle("Loop playback",c.audioLoopCheckbox)],53)
        file.row([toggle("Use file duration",c.audioCheckbox)],53)
        file.row([meters(c)],120)
        pages.append([video,mic,file])

        // POST FX — the 14 original QBRiQ slots in original stack order.
        let rack=quickPostFX(c)
        let optical=detailedFX(c,title:"Optical",indices:[0,1,2,3])
        let toneFX=detailedFX(c,title:"Colour & relief",indices:[4,5,6,7])
        let graphicFX=detailedFX(c,title:"Graphic / sorting",indices:[8,9,12])
        let temporalFX=detailedFX(c,title:"Temporal / feedback",indices:[10,11,13])
        pages.append([rack,optical,toneFX,graphicFX,temporalFX])

        // EXPORT — exact entry fields with large hit targets.
        let output=LiveCard("Output format")
        output.row([liveLabel("Resolution preset")],22).row([popup(c.resolutionPopup)],44)
        output.row([entry("Width",c.exportWidth),entry("Height",c.exportHeight)],78)
        output.row([entry("Duration / s",c.exportDuration),entry("FPS",c.exportFPS)],78)
        output.row([toggle("Use audio duration",c.audioCheckbox)],54)
        let fade=LiveCard("Opening fade")
        fade.row([toggle("Fade from colour",c.fadeCheckbox)],58)
        fade.row([entry("Fade duration / s",c.fadeSecondsField)],78)
        fade.row([colorField("Fade colour",c.fadeColorWell)],52)
        let render=LiveCard("Record / render")
        render.row([command("Export video…",c.exportButton,dynamicTitle:{c.exporting ? "Rendering…" : "Export video…"})],76)
        let renderStatus=liveLabel("",14,.medium)
        renderStatus.textColor=liveMuted
        refreshers.append {
            let text=c.exportActivity.map{$0.title+" · "+$0.fileName} ?? c.exportStatus.stringValue
            if renderStatus.stringValue != text {renderStatus.stringValue=text;renderStatus.toolTip=text}
        }
        render.row([renderStatus],28)
        render.row([mirroredText(c.audioPathLabel)],25)
        render.row([mirroredText(c.captureStatus)],25)
        let still=LiveCard("Snapshot")
        let savePNG=LivePadButton("Save PNG",titleSize:18,prominent:true,onTap:{[weak c] _ in c?.saveSnapshot(nil)})
        let configurePNG=LivePadButton("Snapshot settings…",onTap:{[weak c] _ in c?.configureSnapshots(nil)})
        let pngInfo=liveLabel("",14,.medium);pngInfo.textColor=liveMuted
        refreshers.append {
            savePNG.present(c.snapshotBusy ? "Saving…" : "Save PNG",enabled:!c.snapshotBusy && !c.exporting)
            configurePNG.present("Snapshot settings…",enabled:!c.snapshotBusy)
            pngInfo.stringValue=c.snapshotDescription;pngInfo.toolTip=c.snapshotDescription
        }
        still.row([savePNG],66).row([configurePNG],50).row([pngInfo],32)
        still.row([mirroredText(c.snapshotStatus)],28)
        pages.append([output,fade,render,still])
    }
}

final class Controls: NSObject {
    private(set) lazy var recorder=PerformanceRecorder(controls:self)
    private var automationBatch=false
    private let timelinePlacementKey="MetalLiveEffects.timelineFloating"
    private let liveFrameName="MetalLiveEffects.LiveUI"
    private let timelineFrameName="MetalLiveEffects.RecordingTimeline"
    private var timelineWindow:LiveWindow?
    private var timelineFullScreenTransition=false
    private var afterTimelineFullScreen:(()->Void)?
    private(set) lazy var timelineIsFloating:Bool = {
        // A separate timeline is the original v32 workflow; remember any change.
        (UserDefaults.standard.object(forKey:self.timelinePlacementKey) as? Bool) ?? true
    }()
    var floatingTimelineVisible:Bool {
        guard timelineIsFloating,let win=timelineWindow else {return false}
        return win.isVisible && !win.isMiniaturized
    }
    func isTimelineWindow(_ candidate:NSWindow)->Bool {
        guard let win=timelineWindow else {return false}
        return candidate === win
    }
    @objc func showRecording(_ sender:Any?) {
        if timelineIsFloating {
            // Clicking Timeline in Perform brings its independent window forward.
            // Closing/minimizing it never stops the active take.
            guard recorder.start() else {return}
            showFloatingRecording()
        } else {
            if detachedMode,let win=controlWindow,win.isVisible,!win.isMiniaturized,
               let console=win.contentView as? LiveConsole,console.recordingDockVisible {
                hideRecordingDock();return
            }
            guard recorder.start() else {return}
            showDockedRecording()
        }
    }
    @objc func toggleTimelinePlacement(_ sender:Any?) {
        guard recorder.start() else {return}
        if timelineIsFloating {
            withTimelineWindowed { [weak self] in
                guard let self=self else {return}
                self.timelineIsFloating=false
                UserDefaults.standard.set(false,forKey:self.timelinePlacementKey)
                self.showDockedRecording()
            }
        } else {
            timelineIsFloating=true
            UserDefaults.standard.set(true,forKey:timelinePlacementKey)
            showFloatingRecording()
        }
    }
    private func showDockedRecording() {
        guard !timelineIsFloating else {return}
        let body=recorder.dockView()
        if let win=timelineWindow {
            _=win.makeFirstResponder(nil)
            if win.isMiniaturized {win.deminiaturize(nil)}
            win.orderOut(nil)
            if win.contentView === body {
                let size=body.bounds.size
                win.contentView=NSView(frame:NSRect(origin:.zero,size:size))
            }
        }
        if !detachedMode {toggleDetached(nil)}
        guard let win=controlWindow,let console=win.contentView as? LiveConsole else {return}
        win.contentMinSize=NSSize(width:820,height:584)
        if !win.styleMask.contains(.fullScreen),!controlFullScreenTransition {
            let current=console.bounds.size
            let target=NSSize(width:max(820,current.width),height:max(584,current.height))
            if target != current {win.setContentSize(target)}
        }
        recorder.updatePlacement(floating:false)
        console.setRecordingDock(body,visible:true)
        showControlWindow()
    }
    private func preferredTimelineScreen()->NSScreen? {
        let output=host.window?.screen,perform=controlWindow?.screen
        // Prefer the unused display in a three-monitor setup.
        let unused=NSScreen.screens.filter{ $0 !== output && $0 !== perform }
        return unused.first(where:{$0.visibleFrame.width >= $0.visibleFrame.height}) ?? unused.first ?? perform ?? output ?? NSScreen.main
    }
    private func makeTimelineWindow()->LiveWindow {
        if let win=timelineWindow {return win}
        let visible=preferredTimelineScreen()?.visibleFrame ?? NSRect(x:0,y:0,width:1440,height:900)
        let width=max(820,min(1320,visible.width-40))
        let height=max(340,min(800,visible.height-70))
        let r=NSRect(x:0,y:0,width:width,height:height)
        let win=LiveWindow(contentRect:r,styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        win.title="Error — \(ApplicationIdentity.version) · Timeline"
        win.isReleasedWhenClosed=false
        win.contentView=NSView(frame:r)
        win.appearance=NSAppearance(named:.darkAqua);win.backgroundColor=liveBackground
        win.contentMinSize=NSSize(width:820,height:340)
        win.collectionBehavior=[.fullScreenPrimary]
        win.delegate=NSApp.delegate as? AppDelegate
        // Restore the user's placement, and fall back if a monitor was unplugged.
        let restored=win.setFrameUsingName(timelineFrameName)
        if !restored || !frameIsReachable(win.frame) {
            win.setContentSize(NSSize(width:width,height:height))
            win.setFrameTopLeftPoint(NSPoint(x:max(visible.minX,visible.midX-win.frame.width/2),y:visible.maxY-20))
        }
        _=win.setFrameAutosaveName(timelineFrameName)
        timelineWindow=win
        return win
    }
    private func frameIsReachable(_ frame:NSRect)->Bool {
        NSScreen.screens.contains { screen in
            let overlap=screen.visibleFrame.intersection(frame)
            return overlap.width>=min(300,frame.width) && overlap.height>=min(150,frame.height)
        }
    }
    private func showFloatingRecording() {
        guard timelineIsFloating else {return}
        let body=recorder.dockView()
        if let win=controlWindow,let console=win.contentView as? LiveConsole {
            if console.recordingDockVisible {_=win.makeFirstResponder(nil)}
            console.releaseRecordingDock()
            win.contentMinSize=NSSize(width:600,height:340)
        }
        let win=makeTimelineWindow()
        if win.contentView !== body {
            let size=win.contentView?.bounds.size ?? NSSize(width:1040,height:650)
            body.removeFromSuperview()
            body.frame=NSRect(origin:.zero,size:size)
            body.autoresizingMask=[.width,.height]
            win.contentView=body
        }
        body.isHidden=false
        body.autoresizingMask=[.width,.height]
        recorder.updatePlacement(floating:true)
        if win.isMiniaturized {win.deminiaturize(nil)}
        win.makeKeyAndOrderFront(nil)
    }
    func hideRecordingDock() {
        guard let win=controlWindow,let console=win.contentView as? LiveConsole else {return}
        _=win.makeFirstResponder(nil)
        console.setRecordingDock(nil,visible:false)
        win.contentMinSize=NSSize(width:600,height:340)
    }
    func hideRecordingTimeline() {
        hideRecordingDock()
        hideFloatingTimeline()
    }
    private func withTimelineWindowed(_ action:@escaping ()->Void) {
        guard let win=timelineWindow else {action();return}
        if timelineFullScreenTransition {afterTimelineFullScreen=action;return}
        if win.styleMask.contains(.fullScreen) {
            afterTimelineFullScreen=action;timelineFullScreenTransition=true
            win.toggleFullScreen(nil)
        } else {action()}
    }
    func hideFloatingTimeline(returnFocus:Bool=true) {
        guard timelineWindow != nil else {return}
        withTimelineWindowed { [weak self] in
            guard let self=self,let win=self.timelineWindow else {return}
            _=win.makeFirstResponder(nil);win.orderOut(nil)
            if returnFocus {
                if self.detachedMode,self.controlWindow?.isVisible==true {self.controlWindow?.makeKeyAndOrderFront(nil)}
                else {self.host.window?.makeKeyAndOrderFront(nil)}
            }
        }
    }
    @objc func toggleTimelineFullScreen(_ sender:Any?) {
        guard timelineIsFloating,!timelineFullScreenTransition,let win=timelineWindow else {return}
        if win.isMiniaturized {win.deminiaturize(nil)}
        win.makeKeyAndOrderFront(nil);timelineFullScreenTransition=true;win.toggleFullScreen(nil)
    }
    func timelineWindowWillEnterOrExitFullScreen(_ candidate:NSWindow) {
        if isTimelineWindow(candidate) {timelineFullScreenTransition=true}
    }
    func timelineWindowDidEnterFullScreen(_ candidate:NSWindow) {
        guard isTimelineWindow(candidate) else {return}
        timelineFullScreenTransition=false
        if afterTimelineFullScreen != nil {
            timelineFullScreenTransition=true
            DispatchQueue.main.async { [weak candidate] in candidate?.toggleFullScreen(nil) }
        }
    }
    func timelineWindowDidExitFullScreen(_ candidate:NSWindow) {
        guard isTimelineWindow(candidate) else {return}
        timelineFullScreenTransition=false
        let action=afterTimelineFullScreen;afterTimelineFullScreen=nil;action?()
    }
    func timelineWindowFullScreenFailed(_ candidate:NSWindow) {
        guard isTimelineWindow(candidate) else {return}
        timelineFullScreenTransition=false
        let action=afterTimelineFullScreen;afterTimelineFullScreen=nil
        if !candidate.styleMask.contains(.fullScreen) {action?()}
    }
    func automationDidChange() {
        if !automationBatch {recorder.captureChange()}
    }
    let renderer: Renderer
    let panel = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 312, height: 1110))
    let device: MTLDevice
    let host: NSView
    private var controlsScroll: NSScrollView!
    private let visibilityButton = NSButton(title:"Hide UI", target:nil, action:nil)
    private let detachButton = NSButton(title:"Detach UI", target:nil, action:nil)
    private var controlWindow: LiveWindow?
    private var afterControlFullScreen: (() -> Void)?
    private var controlFullScreenTransition = false
    private(set) var detachedMode = false
    private var detachedPositioned = false
    var resolutionPopup = NSPopUpButton()
    var exportWidth = NSTextField(string: "1920")
    var exportHeight = NSTextField(string: "1080")
    var exportDuration = NSTextField(string: "15")
    var exportFPS = NSTextField(string: "60")
    var cameraButton=NSButton()
    var cameraPopup=NSPopUpButton()
    var microphoneButton=NSButton()
    var microphonePopup=NSPopUpButton()
    var cameraDistort=NSButton()
    var cameraOverlay=NSButton()
    var cameraMix=NSSlider()
    var visualSourcePopup=NSPopUpButton()
    var videoFileButton=NSButton()
    var videoLoopToggle=NSButton()
    var videoPathLabel=NSTextField(labelWithString:"No video file")
    var cameraMirror=NSButton()
    var cameraStrength=NSSlider()
    var cameraStrengthValue=NSTextField(string:"")
    var captureStatus=NSTextField(labelWithString:"Camera and microphone off")
    var captureTimer: Timer?
    var cameraDevices: [AVCaptureDevice]=[]
    var microphoneDevices: [AVCaptureDevice]=[]
    var capturePending=false
    var geometryPopup=NSPopUpButton()
    var depthPopup=NSPopUpButton()
    var geoSliders: [NSSlider]=[]
    var geoValues: [NSTextField]=[]
    var geoInvert=NSButton()
    var geoBackground=NSColorWell(frame:.zero)
    var audioURL: URL?
    var audioPlayer: AVAudioPlayer?
    var audioPlayButton = NSButton()
    var audioLoopCheckbox = NSButton()
    var audioPlaybackTimer: Timer?
    var audioPathLabel = NSTextField(labelWithString:"No audio selected")
    var audioCheckbox = NSButton(checkboxWithTitle:"Use audio duration",target:nil,action:nil)
    var fadeCheckbox = NSButton(checkboxWithTitle:"Fade in from colour",target:nil,action:nil)
    var fadeSecondsField = NSTextField(string:"2.0")
    var fadeColorWell = NSColorWell(frame:.zero)
    private var snapshotPreferences=SnapshotPreferences.load()
    private(set) var snapshotBusy=false
    private var snapshotNoticeUntil:Double=0
    let snapshotStatus=NSTextField(labelWithString:"Ready to capture")
    private let snapshotQuickButton=NSButton(title:"Snapshot",target:nil,action:nil)
    var snapshotNotice:String? {
        snapshotBusy || ProcessInfo.processInfo.systemUptime<snapshotNoticeUntil ? snapshotStatus.stringValue : nil
    }
    var snapshotDescription:String {
        let output=renderer.snapshotSize.map{"Output "+$0.description} ?? "Output pixels"
        let size=snapshotPreferences.outputSize ? output : snapshotPreferences.custom.description
        let folder=snapshotPreferences.rememberFolder ? (snapshotPreferences.folder?.lastPathComponent ?? "Ask for folder") : "Ask each time"
        return size+" · "+folder
    }
    private func snapshotFeedback(_ message:String) {
        snapshotStatus.stringValue=message; snapshotNoticeUntil=ProcessInfo.processInfo.systemUptime+5
        let saved=message.hasPrefix("Saved PNG")
        snapshotQuickButton.title=snapshotBusy ? "Saving…" : (saved ? "Saved PNG" : "Snapshot")
        if saved {
            let until=snapshotNoticeUntil
            DispatchQueue.main.asyncAfter(deadline:.now()+2) { [weak self] in
                guard let self=self,self.snapshotNoticeUntil==until,!self.snapshotBusy else {return}
                self.snapshotQuickButton.title="Snapshot"
            }
        }
        snapshotQuickButton.isEnabled = !snapshotBusy && !exporting
        snapshotQuickButton.toolTip=message
    }
    @objc func configureSnapshots(_ sender:Any?) {
        guard !snapshotBusy else {return}
        let dialog=SnapshotSettingsDialog(preferences:snapshotPreferences,output:renderer.snapshotSize)
        if let settings=dialog.run() {
            snapshotPreferences=settings;settings.store()
            snapshotFeedback("Snapshot settings saved")
        }
    }
    @objc func saveSnapshot(_ sender:Any?) {
        guard !snapshotBusy,!exporting else {NSSound.beep();return}
        snapshotBusy=true
        snapshotFeedback("Capturing PNG…")
        // Capture first, before the folder picker or any other modal UI can
        // move the performance clock or alter the visible input frame.
        let capturedAt=Date()
        let capture:SnapshotReadback
        do {capture=try renderer.makeSnapshot(custom:snapshotPreferences.outputSize ? nil : snapshotPreferences.custom)}
        catch {
            snapshotBusy=false;snapshotFeedback("Snapshot failed")
            let alert=NSAlert();alert.messageText="Snapshot unavailable";alert.informativeText=error.localizedDescription;alert.runModal();return
        }
        var folder=snapshotPreferences.rememberFolder ? snapshotPreferences.folder : nil
        if folder.map({SnapshotPreferences.usable($0)}) != true {
            folder=SnapshotPreferences.chooseFolder(current:folder)
        }
        guard let destinationFolder=folder else {snapshotBusy=false;snapshotFeedback("Snapshot cancelled");return}
        if snapshotPreferences.rememberFolder {
            snapshotPreferences.folder=destinationFolder;snapshotPreferences.store()
        }
        let url=SnapshotReadback.destination(in:destinationFolder,size:capture.size,date:capturedAt)
        snapshotFeedback("Saving PNG · "+capture.size.description)
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let failure:String?
            do {try capture.save(to:url);failure=nil}
            catch {failure=error.localizedDescription}
            DispatchQueue.main.async {
                guard let self=self else {return}
                self.snapshotBusy=false
                if let failure=failure {
                    self.snapshotFeedback("Snapshot failed")
                    let alert=NSAlert();alert.messageText="Snapshot failed";alert.informativeText=failure;alert.runModal()
                } else {
                    self.snapshotFeedback("Saved PNG · "+capture.size.description)
                    self.snapshotStatus.toolTip=url.path
                }
            }
        }
    }
    var exportButton = NSButton()
    var exportStatus = NSTextField(labelWithString: "")
    var exporting = false
    var exportProgress:Double = 0
    private(set) var exportActivity:ExportActivity?
    private func publishExportActivity(_ value:ExportActivity?) {
        exportActivity=value
        (controlWindow?.contentView as? LiveConsole)?.refreshExportActivity()
        recorder.refreshExport()
    }
    func dismissExportActivity() {
        guard !exporting else {return}
        publishExportActivity(nil)
    }
    var quitAfterExport = false
    var cancelAndQuit = false
    private var previewWasPaused = false
    var values: [NSTextField] = []
    var sliders: [NSSlider] = []
    var effectPopup = NSPopUpButton()
    var presetPopup = NSPopUpButton()
    var transitionSlider = NSSlider()
    var transitionValue = NSTextField(labelWithString: "")
    var presets: [Preset] = []
    var postSliders:[NSSlider]=[]
    var postValues:[NSTextField]=[]
    var shapePopup=NSPopUpButton()
    var halftoneToggle=NSButton()
    var halftoneGainSlider=NSSlider()
    var halftoneGainValue=NSTextField(string:"1.00")
    var fxMasterToggle=NSButton()
    var fxSliders:[NSSlider]=[]
    var fxValues:[NSTextField]=[]
    var fxMemory:[Float]=Array(repeating:0.65,count:14)
    var gridToggle=NSButton()
    var pointerToggle=NSButton()
    var liquidToggle=NSButton()
    var liquidSliders:[NSSlider]=[]
    var liquidValues:[NSTextField]=[]
    let names = ["SPEED", "TURBULENCE", "SCALE"]
    let maxima: [Double] = [4, 4, 4]
    let effects = ["Fluid", "Swirl", "Waves", "Fractal", "Tunnel", "Kaleidoscope", "Plasma", "Vortex", "Fire"]
    let storageURL: URL = {
        return ApplicationIdentity.dataDirectory.appendingPathComponent("presets.json")
    }()

    // The attached panel remains the source of truth. Live UI binds to its
    // controls and never creates a second renderer, media session or preset store.
    private func overlayFrame() -> NSRect {
        return NSRect(x:max(12,host.bounds.width-330),y:12,width:312,
                      height:max(180,min(870,host.bounds.height-52)))
    }
    private func preferredPerformanceScreen()->NSScreen? {
        let output=host.window?.screen ?? NSScreen.main
        let separate=NSScreen.screens.filter{$0 !== output}
        let available=separate.filter{$0 !== timelineWindow?.screen}
        let candidates=available.isEmpty ? separate : available
        return candidates.first(where:{$0.visibleFrame.height>$0.visibleFrame.width}) ?? candidates.first ?? output
    }
    private func makeControlWindow() -> LiveWindow {
        if let existing=controlWindow {return existing}
        let visible=preferredPerformanceScreen()?.visibleFrame ?? NSRect(x:0,y:0,width:1440,height:900)
        let width=max(680,min(1360,visible.width-40))
        let height=max(420,min(visible.width<visible.height ? visible.height-70 : 900,visible.height-70))
        let root=LiveConsole(frame:NSRect(x:0,y:0,width:width,height:height),controls:self)
        let win=LiveWindow(contentRect:root.frame,styleMask:[.titled,.closable,.miniaturizable,.resizable],
                           backing:.buffered,defer:false)
        win.title="Error — \(ApplicationIdentity.version) · Live UI"
        win.isReleasedWhenClosed=false
        win.contentView=root
        win.appearance=NSAppearance(named:.darkAqua)
        win.backgroundColor=liveBackground
        win.contentMinSize=NSSize(width:600,height:340)
        // No fixed-width or maximum-height constraint. This is an independently
        // fullscreen-capable window, including when moved to a second display.
        win.collectionBehavior = [.fullScreenPrimary]
        win.delegate=NSApp.delegate as? AppDelegate
        controlWindow=win
        if win.setFrameUsingName(liveFrameName),frameIsReachable(win.frame) {
            detachedPositioned=true
        }
        _=win.setFrameAutosaveName(liveFrameName)
        return win
    }
    private func positionControlWindow(_ window:LiveWindow) {
        guard !detachedPositioned else {return}
        detachedPositioned=true
        let screen=host.window?.screen ?? NSScreen.main
        guard let screen=screen else {window.center();return}
        let output=host.window?.frame ?? .zero
        let visible=screen.visibleFrame
        let w=window.frame.width,h=window.frame.height
        var target=visible
        var x=visible.maxX-w-12
        var top=min(visible.maxY-12,max(visible.minY+h,output.maxY))
        if let preferred=preferredPerformanceScreen(),preferred !== screen {
            target=preferred.visibleFrame
            x=target.maxX-w-12;top=target.maxY-12
        } else if visible.maxX-output.maxX>=w+16 {
            x=output.maxX+12
        } else if output.minX-visible.minX>=w+16 {
            x=output.minX-w-12
        }
        // Keep the inspector reachable, including on a smaller secondary monitor.
        let fittedHeight=min(h,max(340,target.height-24))
        let fittedWidth=min(w,max(600,target.width-24))
        if fittedHeight<h || fittedWidth<w {
            var frame=window.frame
            frame.size.height=fittedHeight;frame.size.width=fittedWidth
            window.setFrame(frame,display:false)
        }
        x=max(target.minX,min(x,target.maxX-window.frame.width))
        top=min(target.maxY,max(target.minY+window.frame.height,top))
        window.setFrameTopLeftPoint(NSPoint(x:x,y:top))
    }
    private func showControlWindow() {
        guard let win=controlWindow else {return}
        if win.isMiniaturized {win.deminiaturize(nil)}
        win.makeKeyAndOrderFront(nil)
    }
    func isControlWindow(_ candidate:NSWindow) -> Bool {
        guard let win=controlWindow else {return false}
        return candidate === win
    }
    // Native fullscreen is asynchronous. Exit its Space before hiding or
    // reattaching, otherwise a hidden fullscreen inspector can strand the user.
    func controlWindowWillEnterOrExitFullScreen(_ candidate:NSWindow) {
        if isControlWindow(candidate) {controlFullScreenTransition=true}
    }
    func controlWindowDidEnterFullScreen(_ candidate:NSWindow) {
        guard isControlWindow(candidate) else {return}
        controlFullScreenTransition=false
        if afterControlFullScreen != nil {
            controlFullScreenTransition=true
            DispatchQueue.main.async { [weak candidate] in candidate?.toggleFullScreen(nil) }
        }
    }
    func controlWindowDidExitFullScreen(_ candidate:NSWindow) {
        guard isControlWindow(candidate) else {return}
        controlFullScreenTransition=false
        let action=afterControlFullScreen
        afterControlFullScreen=nil
        action?()
    }
    func controlWindowFullScreenFailed(_ candidate:NSWindow) {
        guard isControlWindow(candidate) else {return}
        controlFullScreenTransition=false
        let action=afterControlFullScreen
        afterControlFullScreen=nil
        // If entering failed, a pending hide/reattach can complete normally.
        // If leaving failed, retain the visible Live UI so the user can retry.
        if !candidate.styleMask.contains(.fullScreen) {action?()}
    }
    private func withControlWindowed(_ action:@escaping ()->Void) {
        guard let win=controlWindow else {action();return}
        if controlFullScreenTransition {afterControlFullScreen=action;return}
        if win.styleMask.contains(.fullScreen) {
            afterControlFullScreen=action
            controlFullScreenTransition=true
            win.toggleFullScreen(nil)
        } else {action()}
    }
    @objc func toggleControlFullScreen(_ sender:Any?) {
        guard detachedMode,let win=controlWindow,!controlFullScreenTransition else {return}
        if win.isMiniaturized {win.deminiaturize(nil)}
        win.makeKeyAndOrderFront(nil)
        controlFullScreenTransition=true
        win.toggleFullScreen(nil)
    }
    func hideDetachedControls(returnFocus:Bool=true) {
        guard controlWindow != nil else {return}
        withControlWindowed { [weak self] in
            guard let self=self,let win=self.controlWindow else {return}
            _=win.makeFirstResponder(nil)
            win.orderOut(nil)
            if returnFocus {self.host.window?.makeKeyAndOrderFront(nil)}
        }
    }
    private func reattachControls() {
        guard let scroll=controlsScroll else {return}
        if let win=controlWindow {
            _=win.makeFirstResponder(nil)
            if win.isMiniaturized {win.deminiaturize(nil)}
            win.orderOut(nil)
        }
        detachedMode=false
        scroll.isHidden=false
        visibilityButton.isHidden=false;detachButton.isHidden=false;snapshotQuickButton.isHidden=false
        host.window?.title="Error — \(ApplicationIdentity.version)"
        host.window?.makeKeyAndOrderFront(nil)
    }
    @objc func toggleDetached(_ sender:Any?) {
        guard let scroll=controlsScroll else {return}
        if detachedMode {
            withControlWindowed { [weak self] in self?.reattachControls() }
        } else {
            _=host.window?.makeFirstResponder(nil)
            let win=makeControlWindow()
            detachedMode=true
            // No scroll view, buttons or input hit targets are visible in the output.
            scroll.isHidden=true
            visibilityButton.isHidden=true;detachButton.isHidden=true;snapshotQuickButton.isHidden=true
            if let view=host as? InteractiveView {view.pointerActive=0;view.pressed=0}
            host.window?.title="Error — \(ApplicationIdentity.version) · Output"
            positionControlWindow(win)
            showControlWindow()
        }
    }
    @objc func toggleUI(_ sender: Any?) {
        guard let scroll=controlsScroll else {return}
        if detachedMode {
            if let win=controlWindow,win.isVisible && !win.isMiniaturized {
                hideDetachedControls()
            } else {
                showControlWindow()
            }
            return
        }
        if !scroll.isHidden {_=host.window?.makeFirstResponder(host)}
        scroll.isHidden.toggle()
        visibilityButton.isHidden=scroll.isHidden
        detachButton.isHidden=scroll.isHidden;snapshotQuickButton.isHidden=scroll.isHidden
    }

    init(renderer: Renderer, host: NSView, device: MTLDevice) {
        self.renderer = renderer
        self.device = device
        self.host = host
        super.init()
        let defaults=UserDefaults.standard
        exportWidth.stringValue=defaults.string(forKey:"Error.Export.width") ?? "1920"
        exportHeight.stringValue=defaults.string(forKey:"Error.Export.height") ?? "1080"
        exportFPS.stringValue=defaults.string(forKey:"Error.Export.fps") ?? "60"
        exportDuration.stringValue=defaults.string(forKey:"Error.Export.duration") ?? "15"
        panel.material = .hudWindow
        panel.blendingMode = .withinWindow
        panel.state = .active
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 16
        panel.layer?.masksToBounds = true
        let scroll = NSScrollView(frame:overlayFrame())
        scroll.autoresizingMask = [.minXMargin,.height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        panel.frame = NSRect(x:0,y:0,width:312,height:2040)
        scroll.documentView = panel
        controlsScroll = scroll
        host.addSubview(scroll)
        visibilityButton.frame = NSRect(x:max(0,host.bounds.width-112),y:max(0,host.bounds.height-36),width:100,height:28)
        visibilityButton.autoresizingMask = [.minXMargin,.minYMargin]
        visibilityButton.bezelStyle = .rounded
        visibilityButton.target = self
        visibilityButton.action = #selector(toggleUI(_:))
        host.addSubview(visibilityButton)
        detachButton.frame=NSRect(x:max(0,host.bounds.width-228),y:max(0,host.bounds.height-36),width:108,height:28)
        detachButton.autoresizingMask=[.minXMargin,.minYMargin]
        detachButton.bezelStyle = .rounded
        detachButton.target=self
        detachButton.action=#selector(toggleDetached(_:))
        host.addSubview(detachButton)
        snapshotQuickButton.frame=NSRect(x:max(0,host.bounds.width-336),y:max(0,host.bounds.height-36),width:100,height:28)
        snapshotQuickButton.autoresizingMask=[.minXMargin,.minYMargin]
        snapshotQuickButton.bezelStyle = .rounded
        snapshotQuickButton.target=self;snapshotQuickButton.action=#selector(saveSnapshot(_:))
        snapshotQuickButton.toolTip="Save PNG snapshot (⌘⇧S)"
        host.addSubview(snapshotQuickButton)
        let record=NSButton(title:"Live Recording…",target:self,action:#selector(showRecording(_:)))
        record.frame=NSRect(x:20,y:865,width:270,height:33)
        record.bezelStyle = .rounded;panel.addSubview(record)
        scroll.contentView.scroll(to:NSPoint(x:0,y:2040-scroll.contentSize.height))

        addLabel("LIVE EFFECTS", x:20, y:831, width:270, size:13, bold:true)
        for i in 0..<3 {
            let y = CGFloat(760 - i * 62)
            addLabel(names[i],x:20,y:y+30,width:170,size:10,bold:true)
            let value = numericField("",tag:i)
            value.alignment = .right
            value.frame = NSRect(x:224,y:y+30,width:65,height:17)
            panel.addSubview(value)
            values.append(value)
            let slider = NSSlider(value: Double([renderer.speed,renderer.turbulence,renderer.scale][i]),
                                  minValue:i == 2 ? 0.1 : 0,maxValue:maxima[i],
                                  target:self,action:#selector(changed(_:)))
            slider.tag=i
            slider.frame=NSRect(x:18,y:y+4,width:272,height:24)
            slider.isContinuous=true
            panel.addSubview(slider)
            sliders.append(slider)
        }
        addLabel("EFFECT",x:20,y: 593,width:72,size:10,bold:true)
        effectPopup=NSPopUpButton(frame:NSRect(x:100,y: 586,width:190,height:30),pullsDown:false)
        effectPopup.addItems(withTitles:effects)
        effectPopup.selectItem(at:Int(renderer.mode))
        effectPopup.target=self
        effectPopup.action=#selector(effectChanged(_:))
        panel.addSubview(effectPopup)

        addLabel("SAVED PRESETS",x:20,y: 553,width:270,size:12,bold:true)
        presetPopup=NSPopUpButton(frame:NSRect(x:20,y: 519,width:270,height:29),pullsDown:false)
        presetPopup.target=self
        presetPopup.action=#selector(loadPreset(_:))
        panel.addSubview(presetPopup)
        let save = NSButton(title:"SAVE AS…",target:self,action:#selector(savePreset(_:)))
        save.frame=NSRect(x:20,y: 482,width:132,height:29)
        save.bezelStyle = .rounded
        panel.addSubview(save)
        let remove = NSButton(title:"DELETE",target:self,action:#selector(deletePreset(_:)))
        remove.frame=NSRect(x:158,y: 482,width:132,height:29)
        remove.bezelStyle = .rounded
        panel.addSubview(remove)
        addLabel("TRANSITION",x:20,y: 456,width:155,size:10,bold:true)
        transitionValue=numericField("2.0",tag:100)
        transitionValue.alignment = .right
        transitionValue.frame=NSRect(x:219,y: 456,width:70,height:18)
        panel.addSubview(transitionValue)
        transitionSlider=NSSlider(value:2,minValue:0,maxValue:10,target:self,action:#selector(transitionChanged(_:)))
        transitionSlider.frame=NSRect(x:18,y: 429,width:272,height:25)
        transitionSlider.isContinuous=true
        panel.addSubview(transitionSlider)

        addLabel("EXPORT VIDEO",x:20,y: 396,width:110,size:12,bold:true)
        resolutionPopup = NSPopUpButton(frame:NSRect(x:133,y:391,width:157,height:26),pullsDown:false)
        resolutionPopup.addItems(withTitles:["RESOLUTION", "8K · 7680×4320", "4K · 3840×2160", "2K · 2560×1440", "HD · 1920×1080", "SD · 720×480", "CUSTOM"])
        syncExportResolutionPreset()
        resolutionPopup.target=self
        resolutionPopup.action=#selector(resolutionPresetChanged(_:))
        panel.addSubview(resolutionPopup)
        let captions=["WIDTH","HEIGHT","DURATION (S)","FPS"]
        let fields=[exportWidth,exportHeight,exportDuration,exportFPS]
        for i in 0..<4 {
            let x:CGFloat=i % 2 == 0 ? 20 : 158
            let y:CGFloat=i < 2 ? 357 : 304
            addLabel(captions[i],x:x,y:y+25,width:128,size:10,bold:true)
            let field=fields[i]
            field.frame=NSRect(x:x,y:y,width:130,height:24)
            field.font=NSFont.monospacedDigitSystemFont(ofSize:12,weight:.regular)
            field.textColor = .white
            field.backgroundColor=NSColor(white:1,alpha:0.12)
            field.isBezeled=true
            field.bezelStyle = .roundedBezel
            panel.addSubview(field)
        }
        exportButton=NSButton(title:"EXPORT VIDEO…",target:self,action:#selector(exportVideo(_:)))
        exportButton.frame=NSRect(x:20,y: 258,width:270,height:31)
        exportButton.bezelStyle = .rounded
        panel.addSubview(exportButton)
        exportStatus=label("Ready to export",size:10,bold:false)
        exportStatus.lineBreakMode = .byTruncatingMiddle
        exportStatus.frame=NSRect(x:20,y: 214,width:270,height:28)
        panel.addSubview(exportStatus)

        addLabel("AUDIO SOUNDTRACK",x:20,y:180,width:270,size:12,bold:true)
        let chooseAudio=NSButton(title:"CHOOSE AUDIO…",target:self,action:#selector(selectAudio(_:)))
        chooseAudio.frame=NSRect(x:20,y:146,width:126,height:29)
        chooseAudio.bezelStyle = .rounded
        panel.addSubview(chooseAudio)
        audioPlayButton = NSButton(title:"PLAY",target:self,action:#selector(toggleAudioPlayback(_:)))
        audioPlayButton.frame = NSRect(x:150,y:146,width:70,height:29)
        audioPlayButton.bezelStyle = .rounded
        audioPlayButton.bezelColor=livePlayTint
        audioPlayButton.isEnabled = false
        panel.addSubview(audioPlayButton)
        audioLoopCheckbox = NSButton(checkboxWithTitle:"Loop",target:self,action:#selector(audioLoopChanged(_:)))
        audioLoopCheckbox.frame = NSRect(x:225,y:146,width:65,height:29)
        audioLoopCheckbox.contentTintColor = .white
        audioLoopCheckbox.state = .off
        panel.addSubview(audioLoopCheckbox)
        audioPathLabel=label("No audio selected",size:10,bold:false)
        audioPathLabel.frame=NSRect(x:20,y:128,width:270,height:17)
        audioPathLabel.lineBreakMode = .byTruncatingMiddle
        panel.addSubview(audioPathLabel)
        audioCheckbox=NSButton(checkboxWithTitle:"Match video duration to audio",target:self,action:#selector(audioDurationChanged(_:)))
        audioCheckbox.frame=NSRect(x:20,y:105,width:270,height:21)
        audioCheckbox.state = .on
        audioCheckbox.contentTintColor = .white
        panel.addSubview(audioCheckbox)
        fadeCheckbox=NSButton(checkboxWithTitle:"Fade in from colour",target:self,action:nil)
        fadeCheckbox.frame=NSRect(x:20,y:78,width:270,height:21)
        fadeCheckbox.contentTintColor = .white
        panel.addSubview(fadeCheckbox)
        addLabel("FADE (SEC)",x:20,y:51,width:110,size:10,bold:true)
        fadeSecondsField.frame=NSRect(x:123,y:48,width:65,height:24)
        fadeSecondsField.font=NSFont.monospacedDigitSystemFont(ofSize:12,weight:.regular)
        fadeSecondsField.textColor = .white
        fadeSecondsField.backgroundColor=NSColor(white:1,alpha:0.12)
        panel.addSubview(fadeSecondsField)
        fadeColorWell.frame=NSRect(x:205,y:46,width:84,height:28)
        fadeColorWell.color = .black
        panel.addSubview(fadeColorWell)
        // Preserve every existing control, then place liquid controls below them.
        for subview in panel.subviews {
            var f=subview.frame;f.origin.y += 1170;subview.frame=f
        }
        addLabel("LIQUID SURFACE / DROPLETS",x:20,y:218,width:270,size:12,bold:true)
        liquidToggle=NSButton(checkboxWithTitle:"Enable liquid droplets",target:self,action:#selector(liquidChanged(_:)))
        liquidToggle.frame=NSRect(x:20,y:190,width:270,height:24)
        liquidToggle.contentTintColor = .white
        panel.addSubview(liquidToggle)
        let labels=["GRAVITY X","GRAVITY Y","DENSITY","DROP SIZE","VISCOSITY","TRAIL LENGTH","REFRACTION","TRAIL GLOW"]
        let initial:[Double]=[0,-1,0.5,0.5,0.4,0.7,0.8,0.25]
        for i in 0..<8 {
            let row=i/2,col=i%2
            let x:CGFloat=col==0 ? 20 : 158
            let y:CGFloat=148-CGFloat(row)*39
            addLabel(labels[i],x:x,y:y+16,width:88,size:9,bold:true)
            let value=numericField(String(format:"%.2f",initial[i]),tag:300+i)
            value.frame=NSRect(x:x+88,y:y+14,width:40,height:19)
            panel.addSubview(value);liquidValues.append(value)
            let slider=NSSlider(value:initial[i],minValue:i<2 ? -2 : 0,maxValue:i<2 ? 2 : 1,target:self,action:#selector(liquidChanged(_:)))
            slider.tag=i;slider.frame=NSRect(x:x,y:y-5,width:128,height:21)
            slider.isContinuous=true
            panel.addSubview(slider)
            liquidSliders.append(slider)
        }
        addLabel("COLOUR / IMAGE / AUDIO REACTIVITY",x:20,y:1114,width:275,size:12,bold:true)
        let controls:[(String,Double,Double,Double)]=[
            ("EXPOSURE",-3,3,0),("SATURATION",0,3,1),("HUE ROTATION",-1,1,0),
            ("CONTRAST",0,3,1),("THRESHOLD",0,1,0),("SHARPNESS",0,4,0),
            ("PIXELATION SIZE",1,80,1),("HALFTONE SIZE",2,80,12),
            ("COLOUR RANGE LOW",0,0.99,0),("COLOUR RANGE HIGH",0.01,1,1),
            ("AUDIO REACTIVITY",0,1,0)]
        for (i,c) in controls.enumerated() {
            let y=CGFloat(i==7 ? 242 : 1068-i*59)
            addLabel(c.0,x:20,y:y+26,width:200,size:10,bold:true)
            let value=numericField(String(format:"%.2f",c.3),tag:200+i)
            value.alignment = .right
            value.frame=NSRect(x:229,y:y+26,width:60,height:18)
            panel.addSubview(value);postValues.append(value)
            let slider=NSSlider(value:c.3,minValue:c.1,maxValue:c.2,target:self,action:#selector(postChanged(_:)))
            slider.tag=i;slider.isContinuous=true
            slider.frame=NSRect(x:18,y:y,width:272,height:23)
            panel.addSubview(slider);postSliders.append(slider)
        }
        halftoneToggle=NSButton(checkboxWithTitle:"Enable halftone",target:self,action:#selector(postChanged(_:)))
        halftoneToggle.contentTintColor = .white
        halftoneToggle.frame=NSRect(x:20,y:451,width:270,height:22)
        panel.addSubview(halftoneToggle)
        addLabel("HALFTONE SHAPE",x:20,y:423,width:125,size:10,bold:true)
        shapePopup=NSPopUpButton(frame:NSRect(x:145,y:415,width:145,height:28),pullsDown:false)
        shapePopup.addItems(withTitles:["Dots","Squares","Diamonds","Triangles","Crosses","Pluses","Stars","ASCII glyphs"])
        shapePopup.target=self;shapePopup.action=#selector(postChanged(_:));panel.addSubview(shapePopup)
        gridToggle=NSButton(checkboxWithTitle:"Offset halftone grid",target:self,action:#selector(postChanged(_:)))
        gridToggle.frame=NSRect(x:20,y:386,width:260,height:25);gridToggle.contentTintColor = .white
        panel.addSubview(gridToggle)
        pointerToggle=NSButton(checkboxWithTitle:"Pointer influences effects",target:self,action:#selector(postChanged(_:)))
        pointerToggle.state = .on
        pointerToggle.frame=NSRect(x:20,y:354,width:270,height:25);pointerToggle.contentTintColor = .white
        panel.addSubview(pointerToggle)
        addLabel("HALFTONE INK GAIN",x:20,y:325,width:170,size:10,bold:true)
        halftoneGainValue=numericField("1.00",tag:501)
        halftoneGainValue.frame=NSRect(x:229,y:325,width:60,height:18);panel.addSubview(halftoneGainValue)
        halftoneGainSlider=NSSlider(value:1,minValue:0,maxValue:2,target:self,action:#selector(postChanged(_:)))
        halftoneGainSlider.frame=NSRect(x:18,y:299,width:272,height:23);halftoneGainSlider.isContinuous=true
        panel.addSubview(halftoneGainSlider)
        installCaptureAndGeometry()
        installPostFXRack()
        postChanged(nil)
        for i in 0..<3 { updateValue(i) }
        readPresets()
        refreshPresets()
    }
    func installCaptureAndGeometry() {
        let newHeight: CGFloat=2910
        panel.frame=NSRect(x:0,y:0,width:312,height:newHeight)
        addLabel("VISUAL SOURCE",x:20,y:2880,width:270,size:13,bold:true)
        visualSourcePopup=NSPopUpButton(frame:NSRect(x:20,y:2845,width:270,height:28),pullsDown:false)
        visualSourcePopup.addItems(withTitles:["Procedural only","Video file","Webcam / takes"])
        visualSourcePopup.target=self;visualSourcePopup.action=#selector(visualSourceChanged(_:))
        panel.addSubview(visualSourcePopup)
        videoFileButton=NSButton(title:"Choose video file…",target:self,action:#selector(chooseVisualMovie(_:)))
        videoFileButton.frame=NSRect(x:20,y:2810,width:270,height:30);videoFileButton.bezelStyle = .rounded
        panel.addSubview(videoFileButton)
        videoPathLabel=label("No video file",size:11,bold:false);videoPathLabel.frame=NSRect(x:20,y:2785,width:270,height:22)
        panel.addSubview(videoPathLabel)
        videoLoopToggle=NSButton(checkboxWithTitle:"Loop video",target:self,action:#selector(cameraChanged(_:)))
        videoLoopToggle.state = .on;videoLoopToggle.contentTintColor = .white
        videoLoopToggle.frame=NSRect(x:20,y:2755,width:125,height:25);panel.addSubview(videoLoopToggle)
        cameraOverlay=NSButton(checkboxWithTitle:"Shader overlay",target:self,action:#selector(cameraChanged(_:)))
        cameraOverlay.contentTintColor = .white
        cameraOverlay.frame=NSRect(x:151,y:2755,width:140,height:25);panel.addSubview(cameraOverlay)
        addLabel("VISUAL BLEND",x:20,y:2729,width:270,size:10,bold:true)
        cameraMix=NSSlider(value:1,minValue:0,maxValue:1,target:self,action:#selector(cameraChanged(_:)))
        cameraMix.isContinuous=true;cameraMix.frame=NSRect(x:18,y:2702,width:272,height:24);panel.addSubview(cameraMix)

        addLabel("LIVE INPUTS",x:20,y:2625,width:270,size:13,bold:true)
        cameraDevices=CaptureSource.devices(.video)
        microphoneDevices=CaptureSource.devices(.audio)
        cameraPopup=NSPopUpButton(frame:NSRect(x:20,y:2590,width:157,height:28),pullsDown:false)
        cameraPopup.addItems(withTitles:cameraDevices.isEmpty ? ["No camera available"] : cameraDevices.map{$0.localizedName})
        panel.addSubview(cameraPopup)
        cameraButton=NSButton(title:"Start camera",target:self,action:#selector(toggleCamera(_:)))
        cameraButton.frame=NSRect(x:180,y:2590,width:110,height:28)
        cameraButton.bezelStyle = .rounded;panel.addSubview(cameraButton)
        microphonePopup=NSPopUpButton(frame:NSRect(x:20,y:2556,width:157,height:28),pullsDown:false)
        microphonePopup.addItems(withTitles:microphoneDevices.isEmpty ? ["No microphone"] : microphoneDevices.map{$0.localizedName})
        panel.addSubview(microphonePopup)
        microphoneButton=NSButton(title:"Start mic",target:self,action:#selector(toggleMicrophone(_:)))
        microphoneButton.frame=NSRect(x:180,y:2556,width:110,height:28)
        microphoneButton.bezelStyle = .rounded;panel.addSubview(microphoneButton)
        cameraDistort=NSButton(checkboxWithTitle:"Shader distortion",target:self,action:#selector(cameraChanged(_:)))
        cameraDistort.frame=NSRect(x:20,y:2528,width:150,height:23)
        cameraDistort.contentTintColor = .white;cameraDistort.state = .on
        panel.addSubview(cameraDistort)
        cameraMirror=NSButton(checkboxWithTitle:"Mirror camera",target:self,action:#selector(cameraChanged(_:)))
        cameraMirror.frame=NSRect(x:175,y:2528,width:115,height:23)
        cameraMirror.contentTintColor = .white;cameraMirror.state = .on
        panel.addSubview(cameraMirror)
        addLabel("DISTORTION STRENGTH",x:20,y:2502,width:200,size:10,bold:true)
        cameraStrengthValue=numericField("1.00",tag:500)
        cameraStrengthValue.frame=NSRect(x:229,y:2502,width:60,height:19)
        panel.addSubview(cameraStrengthValue)
        cameraStrength=NSSlider(value:1,minValue:0,maxValue:3,target:self,action:#selector(cameraChanged(_:)))
        cameraStrength.frame=NSRect(x:18,y:2478,width:272,height:23)
        cameraStrength.isContinuous=true;panel.addSubview(cameraStrength)
        captureStatus=label("Camera and microphone off",size:10,bold:false)
        captureStatus.frame=NSRect(x:20,y:2440,width:272,height:35)
        captureStatus.maximumNumberOfLines=2
        captureStatus.lineBreakMode = .byWordWrapping
        panel.addSubview(captureStatus)

        addLabel("3D GEOMETRY",x:20,y:2412,width:270,size:13,bold:true)
        addLabel("TYPE",x:20,y:2386,width:80,size:10,bold:true)
        geometryPopup=NSPopUpButton(frame:NSRect(x:103,y:2379,width:187,height:28),pullsDown:false)
        geometryPopup.addItems(withTitles:["Off","Point cloud","Voxels","Mesh","Columns","Spheres","Ribbons"])
        geometryPopup.target=self;geometryPopup.action=#selector(geometryChanged(_:))
        panel.addSubview(geometryPopup)
        addLabel("DEPTH FROM",x:20,y:2352,width:90,size:10,bold:true)
        depthPopup=NSPopUpButton(frame:NSRect(x:103,y:2345,width:187,height:28),pullsDown:false)
        depthPopup.addItems(withTitles:["Luminance","Red","Green","Blue","Noise","Audio"])
        depthPopup.target=self;depthPopup.action=#selector(geometryChanged(_:))
        panel.addSubview(depthPopup)
        geoInvert=NSButton(checkboxWithTitle:"Invert depth",target:self,action:#selector(geometryChanged(_:)))
        geoInvert.frame=NSRect(x:20,y:2314,width:130,height:25)
        geoInvert.contentTintColor = .white;panel.addSubview(geoInvert)
        addLabel("BACKGROUND",x:150,y:2318,width:94,size:9,bold:true)
        geoBackground.frame=NSRect(x:245,y:2312,width:45,height:27)
        geoBackground.color=NSColor(deviceRed:0.063,green:0.067,blue:0.082,alpha:1)
        geoBackground.target=self;geoBackground.action=#selector(geometryChanged(_:));panel.addSubview(geoBackground)
        let settings: [(String,Double,Double,Double)]=[
            ("GRID DENSITY",8,200,64),("DEPTH",0,400,100),
            ("OBJECT SIZE",5,200,80),("ROTATE X",-180,180,25),
            ("ROTATE Y",-180,180,-25),("ROTATE Z",-180,180,0),
            ("ORBIT °/S",-120,120,15),("ZOOM %",10,300,100),
            ("AUDIO DEPTH",0,200,50)]
        for (i,e) in settings.enumerated() {
            let x: CGFloat=i%2==0 ? 20 : 158
            let y=CGFloat(2280-(i/2)*39)
            addLabel(e.0,x:x,y:y+15,width:85,size:9,bold:true)
            let value=numericField(String(format:"%.2f",e.3),tag:400+i)
            value.frame=NSRect(x:x+85,y:y+13,width:45,height:19)
            panel.addSubview(value);geoValues.append(value)
            let slider=NSSlider(value:e.3,minValue:e.1,maxValue:e.2,target:self,action:#selector(geometryChanged(_:)))
            slider.frame=NSRect(x:x,y:y-6,width:130,height:21)
            slider.isContinuous=true;slider.tag=i
            panel.addSubview(slider);geoSliders.append(slider)
        }
        geometryChanged(nil)
        cameraChanged(nil)
        updateCaptureControls()
        controlsScroll.contentView.scroll(to:NSPoint(x:0,y:max(0,newHeight-controlsScroll.contentSize.height)))
        controlsScroll.reflectScrolledClipView(controlsScroll.contentView)
        captureTimer=Timer.scheduledTimer(withTimeInterval:0.15,repeats:true) { [weak self] _ in
            guard let self=self,!self.capturePending else {return}
            if self.recorder.active && self.recorder.cameraTakeProblem != nil {
                self.captureStatus.stringValue=self.recorder.cameraTakeProblem ?? ""
                return
            }
            if self.renderer.cameraEnabled || self.renderer.microphoneEnabled {
                var message=self.renderer.cameraEnabled ? (self.renderer.capture.frame() == nil ? "Camera waiting for frame" : "Camera live") : "Camera off"
                if self.recorder.capturingCamera {message="● Recording camera take · music clock"}
                if self.renderer.microphoneEnabled {
                    let b=self.renderer.capture.bands()
                    message+=" · Mic \(Int(b.0*100))%\nBass \(Int(b.1*100)) · Mid \(Int(b.2*100)) · High \(Int(b.3*100))"
                }
                self.captureStatus.stringValue=message
            }
        }
    }
    func installPostFXRack() {
        let extra:CGFloat=900
        for subview in panel.subviews {var f=subview.frame;f.origin.y+=extra;subview.frame=f}
        var panelFrame=panel.frame;panelFrame.size.height+=extra;panel.frame=panelFrame
        addLabel("POST FX · GPU RACK",x:20,y:852,width:270,size:12,bold:true)
        fxMasterToggle=NSButton(checkboxWithTitle:"Enable post FX",target:self,action:#selector(fxChanged(_:)))
        fxMasterToggle.contentTintColor = .white;fxMasterToggle.state = .on
        fxMasterToggle.frame=NSRect(x:20,y:824,width:155,height:25)
        panel.addSubview(fxMasterToggle)
        let clear=NSButton(title:"Clear FX",target:self,action:#selector(clearFX(_:)))
        clear.frame=NSRect(x:180,y:821,width:110,height:28);clear.bezelStyle = .rounded
        panel.addSubview(clear)
        for (i,name) in postFXNames.enumerated() {
            let y=CGFloat(771-i*55)
            addLabel(name.uppercased(),x:20,y:y+25,width:200,size:10,bold:true)
            let value=numericField("0.00",tag:600+i)
            value.frame=NSRect(x:229,y:y+25,width:60,height:18);panel.addSubview(value);fxValues.append(value)
            let slider=NSSlider(value:0,minValue:0,maxValue:1,target:self,action:#selector(fxChanged(_:)))
            slider.frame=NSRect(x:18,y:y,width:272,height:23);slider.isContinuous=true
            panel.addSubview(slider);fxSliders.append(slider)
        }
        fxChanged(nil)
        controlsScroll.contentView.scroll(to:NSPoint(x:0,y:max(0,panel.bounds.height-controlsScroll.contentSize.height)))
        controlsScroll.reflectScrolledClipView(controlsScroll.contentView)
    }
    @objc func fxChanged(_ sender:Any?) {
        defer {automationDidChange()}
        guard fxSliders.count==14 else {return}
        let a=fxSliders.map{Float($0.doubleValue)}
        for (i,v) in a.enumerated() {
            fxValues[i].stringValue=String(format:"%.2f",v)
            if v>0.0001 {fxMemory[i]=v}
        }
        renderer.postFX=PostFXSettings(enabled:fxMasterToggle.state == .on,amounts:a,remembered:fxMemory)
    }
    @objc func clearFX(_ sender:Any?) {
        for slider in fxSliders {slider.doubleValue=0}
        fxChanged(nil)
    }
    func toggleFX(_ index:Int) {
        guard fxSliders.indices.contains(index) else {return}
        let slider=fxSliders[index]
        if slider.doubleValue>0.0001 {slider.doubleValue=0}
        else {slider.doubleValue=Double(max(0.01,fxMemory[index]));fxMasterToggle.state = .on}
        fxChanged(nil)
    }
    func restoreFX(_ settings:PostFXSettings) {
        let memory=settings.remembered ?? []
        fxMemory=Array(repeating:0.65,count:14)
        for (i,v) in memory.prefix(14).enumerated() {if v.isFinite && v>0 {fxMemory[i]=min(1,v)}}
        for (i,slider) in fxSliders.enumerated() {
            let v=settings.amounts.indices.contains(i) ? settings.amounts[i] : 0
            slider.doubleValue=v.isFinite ? Double(min(1,max(0,v))) : 0
        }
        fxMasterToggle.state=settings.enabled ? .on : .off
        fxChanged(nil)
    }
    func updateCaptureControls() {
        let ready = !exporting && !capturePending
        let microphoneReady=ready && !recorder.active
        videoFileButton.isEnabled=ready
        visualSourcePopup.isEnabled=ready
        cameraButton.title=renderer.cameraEnabled ? "Stop camera" : "Start camera"
        microphoneButton.title=renderer.microphoneEnabled ? "Stop mic" : "Start mic"
        cameraButton.isEnabled=ready && (renderer.cameraEnabled || !cameraDevices.isEmpty)
        microphoneButton.isEnabled=microphoneReady && (renderer.microphoneEnabled || !microphoneDevices.isEmpty)
        cameraPopup.isEnabled=ready && !renderer.cameraEnabled && !cameraDevices.isEmpty
        microphonePopup.isEnabled=microphoneReady && !renderer.microphoneEnabled && !microphoneDevices.isEmpty
        audioCheckbox.isEnabled = !renderer.microphoneEnabled
        audioCheckbox.title=renderer.microphoneEnabled ? "Mic export uses manual duration" : "Match video duration to audio"
        audioPlayButton.isEnabled = !exporting && !renderer.microphoneEnabled && audioPlayer != nil
    }
    @objc func toggleCamera(_ sender:NSButton) {
        guard !exporting,!capturePending else {return}
        capturePending=true;updateCaptureControls()
        if renderer.cameraEnabled {
            renderer.cameraEnabled=false
            renderer.capture.stop(.video) { [weak self] in
                guard let self=self else {return}
                self.capturePending=false;self.captureStatus.stringValue="Camera stopped";self.updateCaptureControls()
                self.recorder.refreshVisualPreview()
            }
        } else {
            let i=cameraPopup.indexOfSelectedItem
            guard cameraDevices.indices.contains(i) else {capturePending=false;updateCaptureControls();return}
            captureStatus.stringValue="Starting camera…"
            renderer.capture.start(.video,device:cameraDevices[i]) { [weak self] error in
                guard let self=self else {return}
                self.capturePending=false;self.renderer.cameraEnabled=error==nil
                self.captureStatus.stringValue=error ?? "Camera live"
                if error==nil {self.visualSourcePopup.selectItem(at:2);self.visualSourceChanged(self.visualSourcePopup)}
                self.updateCaptureControls()
                if let error=error {self.captureAlert(error)}
            }
        }
    }
    @objc func toggleMicrophone(_ sender:NSButton) {
        guard !recorder.active,!exporting,!capturePending else {return}
        capturePending=true;updateCaptureControls()
        if renderer.microphoneEnabled {
            renderer.microphoneEnabled=false
            renderer.capture.stop(.audio) { [weak self] in
                guard let self=self else {return}
                self.capturePending=false;self.captureStatus.stringValue="Microphone stopped"
                self.updateCaptureControls()
            }
        } else {
            let i=microphonePopup.indexOfSelectedItem
            guard microphoneDevices.indices.contains(i) else {capturePending=false;updateCaptureControls();return}
            captureStatus.stringValue="Starting microphone…"
            renderer.capture.start(.audio,device:microphoneDevices[i]) { [weak self] error in
                guard let self=self else {return}
                self.capturePending=false;self.renderer.microphoneEnabled=error==nil
                if error==nil {
                    self.audioPlayer?.pause();self.audioPlaybackTimer?.invalidate();self.audioPlaybackTimer=nil
                    self.renderer.audioIsPlaying=false;self.audioPlayButton.title="PLAY"
                    // Microphone is the active soundtrack and reactivity source.
                    // Manual duration is used because a live source has no file duration.
                    self.captureStatus.stringValue="Mic live · manual export duration"
                } else {self.captureStatus.stringValue=error ?? "Microphone unavailable"}
                self.updateCaptureControls()
                if let error=error {self.captureAlert(error)}
            }
        }
    }
    func captureAlert(_ message:String) {
        let alert=NSAlert();alert.messageText="Live input unavailable";alert.informativeText=message;alert.runModal()
    }
    func setVisualFile(_ url:URL?) {
        renderer.visualFileURL=url;renderer.visualFileStarted=ProcessInfo.processInfo.systemUptime
        if let url=url {
            let exists=FileManager.default.fileExists(atPath:url.path)
            videoPathLabel.stringValue=(exists ? "" : "Missing: ")+url.lastPathComponent
            videoPathLabel.toolTip=url.path
        } else {videoPathLabel.stringValue="No video file";videoPathLabel.toolTip=nil}
    }
    @objc func chooseVisualMovie(_ sender:Any?) {
        guard !exporting,!capturePending else {return}
        if recorder.active {recorder.pause()}
        let open=NSOpenPanel();open.allowedContentTypes=[.movie];open.canChooseFiles=true
        open.canChooseDirectories=false;open.allowsMultipleSelection=false
        guard open.runModal() == .OK,let url=open.url else {return}
        guard VisualMovieReader.duration(of:url) != nil else {captureAlert("Choose a readable video file (MOV, MP4 or another macOS-supported movie).");return}
        if recorder.active {recorder.attachVisualFile(url);return}
        setVisualFile(url);cameraMirror.state = .off
        visualSourcePopup.selectItem(at:1);visualSourceChanged(visualSourcePopup)
    }
    @objc func visualSourceChanged(_ sender:NSPopUpButton) {
        renderer.visualKind=max(0,min(2,sender.indexOfSelectedItem))
        cameraChanged(nil)
        if recorder.active {recorder.visualSelectionChanged(renderer.visualKind)}
    }
    @objc func cameraChanged(_ sender:Any?) {
        defer {automationDidChange()}
        renderer.visualFileLoops=videoLoopToggle.state == .on
        renderer.cameraSettings=CameraSettings(distorted:cameraDistort.state == .on,strength:Float(cameraStrength.doubleValue),mirrored:cameraMirror.state == .on,overlay:cameraOverlay.state == .on,mix:Float(cameraMix.doubleValue))
        cameraStrengthValue.stringValue=String(format:"%.2f",cameraStrength.doubleValue)
    }
    func restoreCamera(_ settings:CameraSettings) {
        cameraDistort.state=settings.distorted ? .on : .off
        cameraMirror.state=settings.mirrored ? .on : .off
        cameraOverlay.state=settings.overlay == true ? .on : .off
        cameraMix.doubleValue=Double(settings.mix ?? 1)
        cameraStrength.doubleValue=Double(settings.strength)
        cameraChanged(nil)
    }
    @objc func geometryChanged(_ sender:Any?) {
        defer {automationDidChange()}
        guard geoSliders.count==9 else {return}
        let values=geoSliders.map{Float($0.doubleValue)}
        for (i,v) in values.enumerated() {geoValues[i].stringValue=String(format:"%.2f",v)}
        let rgb=geoBackground.color.usingColorSpace(.deviceRGB) ?? .black
        renderer.geometry=GeometrySettings(mode:max(0,geometryPopup.indexOfSelectedItem),depthSource:max(0,depthPopup.indexOfSelectedItem),
                                           values:values,invert:geoInvert.state == .on,
                                           background:[Float(rgb.redComponent),Float(rgb.greenComponent),Float(rgb.blueComponent)])
    }
    func restoreGeometry(_ settings:GeometrySettings) {
        geometryPopup.selectItem(at:max(0,min(6,settings.mode)))
        depthPopup.selectItem(at:max(0,min(5,settings.depthSource)))
        for (slider,value) in zip(geoSliders,settings.values) {slider.doubleValue=Double(value)}
        geoInvert.state=settings.invert ? .on : .off
        let bg=settings.background
        if bg.count==3 {geoBackground.color=NSColor(deviceRed:CGFloat(bg[0]),green:CGFloat(bg[1]),blue:CGFloat(bg[2]),alpha:1)}
        geometryChanged(nil)
    }

    @objc func postChanged(_ sender:Any?) {
        defer {automationDidChange()}
        guard postSliders.count==11 else {return}
        let v=postSliders.map {Float($0.doubleValue)}
        for i in 0..<v.count {postValues[i].stringValue=String(format:"%.2f",v[i])}
        renderer.post.exposure=v[0];renderer.post.saturation=v[1];renderer.post.hue=v[2]
        renderer.post.contrast=v[3];renderer.post.threshold=v[4];renderer.post.sharpness=v[5]
        renderer.post.pixelation=v[6];renderer.post.halftoneSize=v[7]
        renderer.post.colorLow=v[8];renderer.post.colorHigh=v[9]
        renderer.post.audioReactive=v[10]
        renderer.post.halftoneShape=Float(shapePopup.indexOfSelectedItem)
        renderer.post.halftoneGrid=gridToggle.state == .on ? 1 : 0
        renderer.post.halftoneEnabled=halftoneToggle.state == .on ? 1 : 0
        renderer.post.halftoneGain=Float(halftoneGainSlider.doubleValue)
        halftoneGainValue.stringValue=String(format:"%.2f",halftoneGainSlider.doubleValue)
        renderer.post.pointerEnabled=pointerToggle.state == .on ? 1 : 0
    }
    @objc func liquidChanged(_ sender:Any) {
        defer {automationDidChange()}
        guard liquidSliders.count==8 else {return}
        let v=liquidSliders.map {Float($0.doubleValue)}
        for i in liquidValues.indices { liquidValues[i].stringValue=String(format:"%.2f",v[i]) }
        renderer.liquidSettings.enabled=liquidToggle.state == .on ? 1 : 0
        renderer.liquidSettings.gravityX=v[0]
        renderer.liquidSettings.gravityY=v[1]
        renderer.liquidSettings.density=v[2]
        renderer.liquidSettings.size=v[3]
        renderer.liquidSettings.viscosity=v[4]
        renderer.liquidSettings.trail=v[5]
        renderer.liquidSettings.refraction=v[6]
        renderer.liquidSettings.glow=v[7]
    }
    func numericField(_ title:String,tag:Int)->NSTextField {
        let field=NSTextField(string:title)
        field.tag=tag
        field.font=NSFont.monospacedDigitSystemFont(ofSize:11,weight:.regular)
        field.alignment = .right
        field.textColor = .white
        field.backgroundColor=NSColor(white:1,alpha:0.12)
        field.isBezeled=true
        field.bezelStyle = .roundedBezel
        field.isEditable=true
        field.isSelectable=true
        field.target=self
        field.action=#selector(numericChanged(_:))
        (field.cell as? NSTextFieldCell)?.sendsActionOnEndEditing=true
        field.toolTip="Type an exact value, then press Return or Tab. Drag the slider for live adjustment."
        return field
    }
    @objc func numericChanged(_ sender:NSTextField) {
        let slider:NSSlider
        switch sender.tag {
        case 0..<3: slider=sliders[sender.tag]
        case 100: slider=transitionSlider
        case 200..<211: slider=postSliders[sender.tag-200]
        case 300..<308: slider=liquidSliders[sender.tag-300]
        case 400..<409: slider=geoSliders[sender.tag-400]
        case 500: slider=cameraStrength
        case 501: slider=halftoneGainSlider
        case 600..<614: slider=fxSliders[sender.tag-600]
        default: return
        }
        if let value=Double(sender.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)),value.isFinite {
            slider.doubleValue=min(slider.maxValue,max(slider.minValue,value))
        }
        sender.stringValue=String(format:"%.2f",slider.doubleValue)
        switch sender.tag {
        case 0..<3: changed(slider)
        case 100: transitionChanged(slider)
        case 200..<211: postChanged(slider)
        case 300..<308: liquidChanged(slider)
        case 400..<409: geometryChanged(slider)
        case 500: cameraChanged(slider)
        case 501: postChanged(slider)
        case 600..<614: fxChanged(slider)
        default: break
        }
    }
    func label(_ title:String,size:CGFloat,bold:Bool)->NSTextField {
        let field=NSTextField(labelWithString:title)
        field.textColor = .white
        field.font = bold ? NSFont.systemFont(ofSize:size,weight:.semibold) : NSFont.monospacedDigitSystemFont(ofSize:size,weight:.regular)
        field.drawsBackground=false
        field.isBezeled=false
        return field
    }
    func addLabel(_ text:String,x:CGFloat,y:CGFloat,width:CGFloat,size:CGFloat,bold:Bool) {
        let item=label(text,size:size,bold:bold)
        item.frame=NSRect(x:x,y:y,width:width,height:19)
        panel.addSubview(item)
    }
    func readPresets() {
        guard let data=try? Data(contentsOf:storageURL),
              let loaded=try? JSONDecoder().decode([Preset].self,from:data) else { return }
        presets=loaded.filter { $0.mode >= 0 && $0.mode < 9 && $0.scale > 0 }
    }
    func persist() {
        do {
            try FileManager.default.createDirectory(at:storageURL.deletingLastPathComponent(),withIntermediateDirectories:true)
            let data=try JSONEncoder().encode(presets)
            try data.write(to:storageURL,options:.atomic)
        } catch {
            let alert=NSAlert()
            alert.messageText="Cannot save presets"
            alert.informativeText=error.localizedDescription
            alert.runModal()
        }
    }
    // Render a representative frame using the actual Metal pipeline, without
    // modifying the live renderer or starting a preset transition.
    func presetThumbnail(_ preset: Preset) -> NSImage? {
        let w=240, h=135
        var params=renderer.post
        params.halftoneEnabled=0;params.halftoneGain=1
        params.time=2; params.aspect=Float(w)/Float(h)
        params.mode=preset.mode; params.nextMode=preset.mode; params.blend=0
        params.speed=preset.speed; params.turbulence=preset.turbulence; params.scale=preset.scale
        params.mouseActive=0; params.mouseDown=0
        var liquid=renderer.liquidSettings
        if let v=preset.visual {
            let a=v.postValues
            if a.count>=11 {
                params.exposure=a[0];params.saturation=a[1];params.hue=a[2]
                params.contrast=a[3];params.threshold=a[4];params.sharpness=a[5]
                params.pixelation=a[6];params.halftoneSize=a[7]
                params.colorLow=a[8];params.colorHigh=a[9];params.audioReactive=a[10]
            }
            params.halftoneEnabled=(v.halftoneEnabled ?? (a.count>7 && a[7]>1.01)) ? 1 : 0
            params.halftoneSize=max(2,params.halftoneSize)
            params.halftoneGain=min(2,max(0,v.halftoneGain ?? 1))
            params.halftoneShape=Float(v.shape);params.halftoneGrid=v.offsetGrid ? 1 : 0
            params.pointerEnabled=v.pointer ? 1 : 0
            let a2=v.liquidValues
            if a2.count>=8 {
                liquid.gravityX=a2[0];liquid.gravityY=a2[1];liquid.density=a2[2];liquid.size=a2[3]
                liquid.viscosity=a2[4];liquid.trail=a2[5];liquid.refraction=a2[6];liquid.glow=a2[7]
            }
            liquid.enabled=v.liquidEnabled ? 1 : 0
        }
        liquid.count=liquid.enabled>0.5 ? Float(min(32,max(1,Int(liquid.density*32)))) : 0
        let simulation=LiquidSimulation()
        simulation.advance(to:Double(params.time),settings:liquid)
        let packed=simulation.state.drops+simulation.state.trails
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        desc.storageMode = .shared; desc.usage = .renderTarget
        guard let texture=device.makeTexture(descriptor:desc),let command=renderer.queue.makeCommandBuffer() else {return nil}
        let camera=renderer.visualSourceFrame(automation:renderer.recordedFrame)
        let cameraStyle=preset.visual?.camera ?? CameraSettings()
        params.sourceMode=camera != nil ? cameraStyle.mode : 0
        params.sourceMix=cameraStyle.mix ?? 1
        params.sourceStrength=cameraStyle.strength;params.sourceMirror=cameraStyle.mirrored ? 1 : 0
        let preview=FrameRenderer(device:device,pipelines:renderer.pipelines)
        let geom=preset.visual?.geometry ?? GeometrySettings()
        let fx=preset.visual?.postFX ?? PostFXSettings()
        // Temporal thumbnails get a small GPU warm-up so the prior-frame
        // effects have a representative history instead of a blank first frame.
        if fx.usesHistory {
            for time in [Float(1.75),Float(1.875)] {
                var warm=params;warm.time=time
                guard preview.encode(command,output:texture,params:warm,liquid:liquid,packed:packed,geometry:geom,camera:camera,postFX:fx) else {return nil}
            }
        }
        guard preview.encode(command,output:texture,params:params,liquid:liquid,packed:packed,geometry:geom,camera:camera,postFX:fx) else {return nil}
        command.commit();command.waitUntilCompleted()
        guard command.status == .completed, let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:w*4,bitsPerPixel:32),let pixels=bitmap.bitmapData else {return nil}
        texture.getBytes(pixels,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
        for i in stride(from:0,to:w*h*4,by:4) {
            let b=pixels[i];pixels[i]=pixels[i+2];pixels[i+2]=b;pixels[i+3]=255
        }
        let image=NSImage(size:NSSize(width:120,height:67.5))
        image.addRepresentation(bitmap)
        return image
    }
    func refreshPresets(select name:String?=nil) {
        presetPopup.removeAllItems()
        presetPopup.addItem(withTitle:"Select a preset…")
        presetPopup.addItems(withTitles:presets.map { $0.name })
        for (index,preset) in presets.enumerated() {
            presetPopup.item(at:index+1)?.image=presetThumbnail(preset)
        }
        if let name=name,let index=presets.firstIndex(where:{$0.name==name}) {
            presetPopup.selectItem(at:index+1)
        } else {presetPopup.selectItem(at:0)}
    }
    func currentPreset(name:String)->Preset {
        return Preset(name:name,mode:Int32(effectPopup.indexOfSelectedItem),
                      speed:Float(sliders[0].doubleValue),
                      turbulence:Float(sliders[1].doubleValue),
                      scale:Float(sliders[2].doubleValue),
                      visual:VisualSettings(postValues:postSliders.map { Float($0.doubleValue) },
                          shape:shapePopup.indexOfSelectedItem,
                          offsetGrid:gridToggle.state == .on,
                          pointer:pointerToggle.state == .on,
                          liquidValues:liquidSliders.map { Float($0.doubleValue) },
                          liquidEnabled:liquidToggle.state == .on,
                          transitionSeconds:transitionSlider.doubleValue,geometry:renderer.geometry,camera:renderer.cameraSettings,
                          halftoneEnabled:halftoneToggle.state == .on,halftoneGain:Float(halftoneGainSlider.doubleValue),
                          postFX:renderer.postFX))
    }
    func restoreVisual(_ settings: VisualSettings) {
        for (slider,value) in zip(postSliders,settings.postValues) { slider.doubleValue=Double(value) }
        if settings.shape >= 0 && settings.shape < shapePopup.numberOfItems {
            shapePopup.selectItem(at:settings.shape)
        }
        gridToggle.state=settings.offsetGrid ? .on : .off
        pointerToggle.state=settings.pointer ? .on : .off
        let storedSize=settings.postValues.count>7 ? settings.postValues[7] : 1
        halftoneToggle.state=(settings.halftoneEnabled ?? (storedSize>1.01)) ? .on : .off
        postSliders[7].doubleValue=storedSize>1.01 ? Double(max(2,storedSize)) : 12
        halftoneGainSlider.doubleValue=Double(settings.halftoneGain ?? 1)
        restoreFX(settings.postFX ?? PostFXSettings())
        postChanged(nil)
        for (slider,value) in zip(liquidSliders,settings.liquidValues) { slider.doubleValue=Double(value) }
        liquidToggle.state=settings.liquidEnabled ? .on : .off
        liquidChanged(liquidToggle)
        transitionSlider.doubleValue=settings.transitionSeconds
        transitionChanged(transitionSlider)
        restoreGeometry(settings.geometry ?? GeometrySettings())
        restoreCamera(settings.camera ?? CameraSettings())
    }
    func updateValue(_ i:Int) { values[i].stringValue=String(format:"%.2f",sliders[i].doubleValue) }
    func applyLive() {
        defer {automationDidChange()}
        renderer.setLive(speed:Float(sliders[0].doubleValue),
                         turbulence:Float(sliders[1].doubleValue),
                         scale:Float(sliders[2].doubleValue),
                         mode:Int32(effectPopup.indexOfSelectedItem))
    }
    @objc func changed(_ sender:NSSlider) {
        defer {automationDidChange()}
        updateValue(sender.tag)
        renderer.setLive(speed:Float(sliders[0].doubleValue),
                         turbulence:Float(sliders[1].doubleValue),
                         scale:Float(sliders[2].doubleValue),
                         mode:Int32(effectPopup.indexOfSelectedItem))
    }
    @objc func effectChanged(_ sender:NSPopUpButton) { applyLive() }
    func stepPreset(_ direction: Int) {
        guard !presets.isEmpty else { return }
        let current = presetPopup.indexOfSelectedItem - 1
        let next: Int
        if presets.indices.contains(current) {
            next = (current + direction + presets.count) % presets.count
        } else {
            next = direction > 0 ? 0 : presets.count - 1
        }
        presetPopup.selectItem(at: next + 1)
        loadPreset(presetPopup)
    }
    func selectEffectByKeyboard(_ index: Int) {
        guard effects.indices.contains(index) else { return }
        effectPopup.selectItem(at: index)
        presetPopup.selectItem(at: 0)
        effectChanged(effectPopup)
    }

    @objc func transitionChanged(_ sender:NSSlider) {
        defer {automationDidChange()}
        renderer.transitionDuration=sender.doubleValue
        transitionValue.stringValue=String(format:"%.2f",sender.doubleValue)
    }
    @objc func loadPreset(_ sender:NSPopUpButton) {
        let index=sender.indexOfSelectedItem-1
        guard presets.indices.contains(index) else { return }
        let preset=presets[index]
        automationBatch=true
        defer {automationBatch=false;automationDidChange()}
        if let visual=preset.visual { restoreVisual(visual) } else {
            restoreGeometry(GeometrySettings());restoreCamera(CameraSettings())
            halftoneToggle.state = .off;halftoneGainSlider.doubleValue=1;postChanged(nil);restoreFX(PostFXSettings())
        }
        renderer.apply(preset)
        effectPopup.selectItem(at:Int(preset.mode))
        for (i,value) in [preset.speed,preset.turbulence,preset.scale].enumerated() {
            sliders[i].doubleValue=Double(value)
            updateValue(i)
        }
    }
    @objc func savePreset(_ sender:NSButton) {
        let alert=NSAlert()
        alert.messageText="Save current settings"
        alert.informativeText="Enter a name for this preset. An existing name will be updated."
        alert.addButton(withTitle:"Save")
        alert.addButton(withTitle:"Cancel")
        let field=NSTextField(frame:NSRect(x:0,y:0,width:280,height:24))
        let selected=presetPopup.indexOfSelectedItem-1
        field.stringValue=presets.indices.contains(selected) ? presets[selected].name : ""
        alert.accessoryView=field
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        let name=field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty else {NSSound.beep();return}
        let preset=currentPreset(name:name)
        if let index=presets.firstIndex(where:{$0.name.caseInsensitiveCompare(name) == .orderedSame}) {
            presets[index]=preset
        } else {presets.append(preset)}
        presets.sort {$0.name.localizedStandardCompare($1.name) == .orderedAscending}
        persist()
        refreshPresets(select:name)
    }
    @objc func deletePreset(_ sender:NSButton) {
        let index=presetPopup.indexOfSelectedItem-1
        guard presets.indices.contains(index) else {NSSound.beep();return}
        let alert=NSAlert()
        alert.messageText="Delete preset \(presets[index].name)?"
        alert.addButton(withTitle:"Delete")
        alert.addButton(withTitle:"Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        presets.remove(at:index)
        persist()
        refreshPresets()
    }
    func clearAudio() {
        audioPlayer?.stop();audioPlaybackTimer?.invalidate();audioPlaybackTimer=nil
        audioPlayer=nil;audioURL=nil;renderer.audioAnalysis=nil;renderer.audioTime=0;renderer.audioIsPlaying=false;renderer.audioClockLinked=false
        audioPathLabel.stringValue="No audio selected";audioPlayButton.title="PLAY";updateCaptureControls()
    }
    @discardableResult func installAudio(_ url:URL)->Bool {
        guard let player=try? AVAudioPlayer(contentsOf:url),player.prepareToPlay() else {return false}
        clearAudio()
        audioURL=url;audioPlayer=player;renderer.audioClockLinked=true
        renderer.audioAnalysis=AudioAnalysis(url:url)
        player.numberOfLoops=audioLoopCheckbox.state == .on ? -1 : 0
        audioPathLabel.stringValue=url.lastPathComponent
        audioPlayButton.title="PLAY";audioPlayButton.isEnabled=true
        if audioCheckbox.state == .on && !renderer.microphoneEnabled {
            exportDuration.stringValue=String(format:"%.3f",player.duration)
        }
        updateCaptureControls();return true
    }
    @objc func selectAudio(_ sender:NSButton) {
        if recorder.active {recorder.chooseAudio();return}
        let open=NSOpenPanel()
        open.canChooseFiles=true;open.canChooseDirectories=false;open.allowsMultipleSelection=false
        open.allowedContentTypes=[.audio,.movie]
        guard open.runModal() == .OK,let url=open.url else {return}
        if !installAudio(url) {
            // Keep AVFoundation-compatible movie soundtracks available for export.
            clearAudio();audioURL=url;audioPathLabel.stringValue=url.lastPathComponent
            renderer.audioAnalysis=AudioAnalysis(url:url)
            exportStatus.stringValue="Audio preview unavailable"
            if audioCheckbox.state == .on {updateAudioDuration()}
        }
    }
    @objc func audioLoopChanged(_ sender:NSButton) {
        if recorder.active {recorder.setLoop(sender.state == .on);return}
        audioPlayer?.numberOfLoops = sender.state == .on ? -1 : 0
    }
    @objc func toggleAudioPlayback(_ sender:NSButton) {
        guard !exporting else {return}
        if recorder.active {recorder.playPause();return}
        guard !renderer.microphoneEnabled,let player = audioPlayer else { return }
        if player.isPlaying {
            player.pause()
            renderer.audioIsPlaying=false
            audioPlayButton.title = "PLAY"
            audioPlaybackTimer?.invalidate()
            audioPlaybackTimer = nil
        } else {
            if player.currentTime >= player.duration - 0.05 { player.currentTime = 0 }
            guard player.play() else {
                exportStatus.stringValue = "Unable to play audio preview"
                return
            }
            renderer.audioIsPlaying=true
            renderer.audioTime=player.currentTime
            audioPlayButton.title = "PAUSE"
            audioPlaybackTimer?.invalidate()
            audioPlaybackTimer = Timer.scheduledTimer(withTimeInterval:1.0/60.0,repeats:true) { [weak self] _ in
                guard let self = self else { return }
                self.renderer.audioTime=self.audioPlayer?.currentTime ?? 0
                if self.audioPlayer?.isPlaying != true {
                    self.renderer.audioIsPlaying=false
                    self.audioPlayButton.title = "PLAY"
                    self.audioPlaybackTimer?.invalidate()
                    self.audioPlaybackTimer = nil
                }
            }
        }
    }
    @objc func audioDurationChanged(_ sender:NSButton) {
        if sender.state == .on { updateAudioDuration() }
    }
    func probeDuration(_ url:URL) -> Double? {
        if let player=audioPlayer,audioURL==url,player.duration.isFinite,player.duration>0 {return player.duration}
        let asset=AVURLAsset(url:url)
        guard let track=asset.tracks(withMediaType:.audio).first else {return nil}
        let duration=CMTimeGetSeconds(track.timeRange.duration)
        return duration.isFinite && duration>0 ? duration : nil
    }
    func updateAudioDuration() {
        guard let url=audioURL else {return}
        if let duration=probeDuration(url) {
            exportDuration.stringValue=String(format:"%.3f",duration)
            exportStatus.stringValue="Audio duration: \(String(format:"%.2f",duration)) s"
        } else {
            exportStatus.stringValue="Could not read audio duration"
        }
    }
    @objc func resolutionPresetChanged(_ sender:NSPopUpButton) {
        let sizes:[(Int,Int)] = [(7680,4320),(3840,2160),(2560,1440),(1920,1080),(720,480)]
        let index=sender.indexOfSelectedItem
        guard index>=1,index<=5 else {return}
        exportWidth.stringValue=String(sizes[index-1].0)
        exportHeight.stringValue=String(sizes[index-1].1)
    }
    private func syncExportResolutionPreset() {
        let sizes:[(Int,Int)]=[(7680,4320),(3840,2160),(2560,1440),(1920,1080),(720,480)]
        let w=Int(exportWidth.stringValue),h=Int(exportHeight.stringValue)
        resolutionPopup.selectItem(at:sizes.firstIndex(where:{$0.0==w && $0.1==h}).map{$0+1} ?? 6)
    }
    @objc func exportVideo(_ sender:NSButton) {
        guard !exporting,!snapshotBusy else {return}
        guard !capturePending else {exportStatus.stringValue="Wait for capture device";return}
        if recorder.active {recorder.pause()}
        let performance=recorder.active ? recorder.project : nil
        if performance != nil && !recorder.audioReady {
            exportStatus.stringValue="Relink project audio before exporting";return
        }
        let liveMic=performance==nil && renderer.microphoneEnabled
        let liveCamera=performance==nil && renderer.visualKind==2 && renderer.cameraEnabled
        let linkedMovie=performance==nil && renderer.visualKind==1 ? renderer.visualFileURL : nil
        if liveCamera && renderer.capture.frame() == nil {
            exportStatus.stringValue="Waiting for camera frame";return
        }
        if performance==nil && renderer.visualKind==1 && linkedMovie==nil {
            captureAlert("Choose a video file before exporting the video-file source.");return
        }
        if let performance=performance {
            // Studio exports only repeatable recorded inputs, never a fresh
            // live webcam. Missing linked media must not silently go black.
            let paths=(performance.cameraTakes ?? []).map{$0.path} + (performance.visualFilePath.map{[$0]} ?? [])
            if let missing=paths.first(where:{!FileManager.default.fileExists(atPath:$0)}) {
                captureAlert("Relink missing visual media: "+URL(fileURLWithPath:missing).lastPathComponent);return
            }
        }
        // Match the whole timeline or soundtrack by default, while allowing
        // a shorter or longer custom duration without changing the project.
        let sourceDuration:Double? = performance?.duration ?? (renderer.microphoneEnabled ? nil : audioURL.flatMap{probeDuration($0)})
        let defaults=UserDefaults.standard
        let previousEncoding=ExportEncoding(
            codec:ExportCodec(rawValue:defaults.string(forKey:"Error.Export.codec") ?? "") ?? .automatic,
            quality:ExportQuality(rawValue:defaults.string(forKey:"Error.Export.quality") ?? "") ?? .balanced,
            customMbps:defaults.object(forKey:"Error.Export.bitrate") == nil ? 16 : defaults.double(forKey:"Error.Export.bitrate"))
        let startDuration=performance.map{String(format:"%.6f",$0.duration)} ?? exportDuration.stringValue
        let dialog=ExportSettingsDialog(width:exportWidth.stringValue,height:exportHeight.stringValue,
            fps:exportFPS.stringValue,duration:startDuration,
            matchSource:performance != nil || audioCheckbox.state == .on,sourceDuration:sourceDuration,
            sourceTitle:performance != nil ? "Full project duration" : "Match audio duration",
            hasAudio:audioURL != nil || liveMic,liveMicrophone:liveMic,encoding:previousEncoding)
        guard let request=dialog.run(project:performance != nil) else {return}
        guard let fadeSeconds=Double(fadeSecondsField.stringValue),
              fadeSeconds.isFinite,fadeSeconds>=0,fadeSeconds<=3600 else {
            let a=NSAlert();a.messageText="Invalid fade duration";a.informativeText="Choose a fade duration between 0 and 3600 seconds in Export controls.";a.runModal();return
        }
        let w=request.width,h=request.height,fps=request.fps,duration=request.duration
        let save=NSSavePanel()
        save.allowedContentTypes=request.encoding.codec.isProRes ? [.quickTimeMovie] : [.mpeg4Movie]
        save.nameFieldStringValue=(performance?.name ?? effects[Int(renderer.mode)].lowercased())+"."+request.encoding.codec.fileExtension
        guard save.runModal() == .OK,let url=save.url else {return}
        var usedPaths=(performance?.cameraTakes ?? []).map{$0.path}
        if let path=performance?.visualFilePath {usedPaths.append(path)}
        if let path=linkedMovie?.path {usedPaths.append(path)}
        if let path=audioURL?.path {usedPaths.append(path)}
        if usedPaths.contains(where:{URL(fileURLWithPath:$0).resolvingSymlinksInPath().standardizedFileURL==url.resolvingSymlinksInPath().standardizedFileURL}) {
            captureAlert("Choose an output filename different from the source media.");return
        }
        let storage=ExportStorageEstimate(request:request,hasAudio:audioURL != nil || liveMic,liveMicrophone:liveMic)
        let destination=url.deletingLastPathComponent()
        if let free=ExportStorageEstimate.available(at:destination),free<storage.workingBytes {
            let alert=NSAlert();alert.alertStyle = .warning
            alert.messageText="Low export disk space"
            alert.informativeText="Available on the selected destination: \(ExportStorageEstimate.describe(free)).\nEstimated output: \(ExportStorageEstimate.describe(storage.finalBytes)). Recommended working space: \(ExportStorageEstimate.describe(storage.workingBytes)).\n\nUse HEVC, a lower bitrate, smaller resolution or another disk. Estimates vary with the image content."
            alert.addButton(withTitle:"Cancel")
            if free>=ExportStorageEstimate.minimumFree {alert.addButton(withTitle:"Export Anyway")}
            guard alert.runModal() == .alertSecondButtonReturn,free>=ExportStorageEstimate.minimumFree else {
                exportStatus.stringValue="Export not started · low disk space";return
            }
        }
        exportWidth.stringValue=String(w);exportHeight.stringValue=String(h);exportFPS.stringValue=String(fps)
        exportDuration.stringValue=String(format:"%.6f",duration);syncExportResolutionPreset()
        if performance==nil {audioCheckbox.state=request.matchSource ? .on : .off}
        defaults.set(exportWidth.stringValue,forKey:"Error.Export.width");defaults.set(exportHeight.stringValue,forKey:"Error.Export.height")
        defaults.set(exportFPS.stringValue,forKey:"Error.Export.fps");defaults.set(exportDuration.stringValue,forKey:"Error.Export.duration")
        defaults.set(request.encoding.codec.rawValue,forKey:"Error.Export.codec")
        defaults.set(request.encoding.quality.rawValue,forKey:"Error.Export.quality")
        defaults.set(request.encoding.customMbps,forKey:"Error.Export.bitrate")
        exportProgress=0
        exporting=true
        snapshotQuickButton.isEnabled=false
        exportButton.isEnabled=false;audioPlayButton.isEnabled=false
        cameraButton.isEnabled=false;microphoneButton.isEnabled=false
        cameraPopup.isEnabled=false;microphonePopup.isEnabled=false
        videoFileButton.isEnabled=false;visualSourcePopup.isEnabled=false
        // Suspend the onscreen Metal draw loop to free GPU time for offline export.
        if let preview = host as? MTKView {
            previewWasPaused = preview.isPaused
            preview.isPaused = true
        }
        let live=liveCamera || liveMic
        exportStatus.stringValue=live ? "Recording live · preview paused" : "Rendering 0% · preview paused"
        publishExportActivity(ExportActivity(phase:live ? .recording : .rendering,fileName:url.lastPathComponent,fraction:0))
        var snapshot=renderer.currentParams(time:0,aspect:Float(w)/Float(h))
        // Offline rendering begins from the selected target preset, not an
        // intermediate blend frozen at the moment Export was clicked.
        snapshot.mode=renderer.mode
        snapshot.nextMode=renderer.mode
        snapshot.blend=0
        snapshot.speed=renderer.speed
        snapshot.turbulence=renderer.turbulence
        snapshot.scale=renderer.scale
        snapshot.mouseActive=0
        snapshot.mouseDown=0
        VideoExporter.render(device:device,pipelines:renderer.pipelines,settings:snapshot,liquidSettings:renderer.liquidSettings,
                             geometry:renderer.geometry,postFX:renderer.postFX,capture:live ? renderer.capture : nil,microphone:liveMic,
                             width:w,height:h,fps:fps,duration:duration,url:url,audioURL:liveMic ? nil : audioURL,
                             fadeSeconds:fadeCheckbox.state == .on ? Float(fadeSeconds) : 0,
                             fadeColor:fadeColorWell.color,project:performance,visualFile:linkedMovie,visualFileLoop:renderer.visualFileLoops,
                             encoding:request.encoding,
                             progress:{[weak self] value in
                                guard let self=self,self.exporting else {return}
                                let fraction=min(1,max(self.exportProgress,value))
                                self.exportProgress=fraction
                                let phase:ExportActivity.Phase=fraction>=0.9 ? .finalizing : (live ? .recording : .rendering)
                                let activity=ExportActivity(phase:phase,fileName:url.lastPathComponent,fraction:fraction)
                                self.exportStatus.stringValue=activity.title+"  \(activity.percent)%"
                                self.publishExportActivity(activity)
                             },completion:{[weak self] error in
                                guard let self=self else{return}
                                self.exporting=false
                                if error==nil {self.exportProgress=1}
                                let phase:ExportActivity.Phase=error==nil ? .saved : .failed
                                self.publishExportActivity(ExportActivity(phase:phase,fileName:url.lastPathComponent,fraction:self.exportProgress))
                                if self.quitAfterExport || self.cancelAndQuit {
                                    (NSApp.delegate as? AppDelegate)?.allowTermination = true
                                    NSApp.terminate(nil)
                                    return
                                }
                                if let preview = self.host as? MTKView {
                                    preview.isPaused = self.previewWasPaused
                                }
                                if self.recorder.active {self.recorder.seek(self.recorder.time)}
                                self.exportButton.isEnabled=true
                                self.snapshotQuickButton.isEnabled = !self.snapshotBusy
                                self.updateCaptureControls()
                                if let error=error {
                                    self.exportStatus.stringValue="Export failed"
                                    let alert=NSAlert()
                                    alert.messageText="Export failed"
                                    alert.informativeText=error
                                    alert.runModal()
                                } else {self.exportStatus.stringValue="Saved: \(url.lastPathComponent)"}
                             })
    }
}
// MARK: - Live project controller
extension Controls {
    func automationControlMap()->[String:NSControl] {
        var m:[String:NSControl]=["mode":effectPopup,"speed":sliders[0],"turbulence":sliders[1],"scale":sliders[2],
            "transition":transitionSlider,"pointer":pointerToggle,"halftone":halftoneToggle,"ink":halftoneGainSlider,
            "shape":shapePopup,"grid":gridToggle,"geometry":geometryPopup,"depthSource":depthPopup,
            "invert":geoInvert,"liquid":liquidToggle,"rack":fxMasterToggle,
            "sourceKind":visualSourcePopup,"sourceWarp":cameraDistort,"sourceOverlay":cameraOverlay,
            "sourceStrength":cameraStrength,"sourceMirror":cameraMirror,"sourceMix":cameraMix,"sourceLoop":videoLoopToggle]
        for (i,key) in automationPostKeys.enumerated() {m[key]=postSliders[i]}
        for (i,s) in geoSliders.enumerated() {m["geo"+String(i)]=s}
        for (i,s) in liquidSliders.enumerated() {m["liq"+String(i)]=s}
        for (i,s) in fxSliders.enumerated() {m["fx"+String(i)]=s}
        return m
    }
    func automationValues()->[String:Float] {
        var v:[String:Float]=[:]
        for (k,c) in automationControlMap() {
            if let s=c as? NSSlider {v[k]=Float(s.doubleValue)}
            else if let p=c as? NSPopUpButton {v[k]=Float(max(0,p.indexOfSelectedItem))}
            else if let b=c as? NSButton {v[k]=b.state == .on ? 1 : 0}
        }
        let bg=geoBackground.color.usingColorSpace(.deviceRGB) ?? .black
        v["bgR"]=Float(bg.redComponent);v["bgG"]=Float(bg.greenComponent);v["bgB"]=Float(bg.blueComponent)
        return v
    }
    func applyAutomationValues(_ v:[String:Float]) {
        let old=automationValues()
        var changed=Set<String>()
        for (key,c) in automationControlMap() {
            guard let value=v[key],abs(value-(old[key] ?? 0))>0.00001 else {continue}
            changed.insert(key)
            if let s=c as? NSSlider {s.doubleValue=Double(value)}
            else if let p=c as? NSPopUpButton {p.selectItem(at:max(0,min(p.numberOfItems-1,Int(value))))}
            else if let b=c as? NSButton {b.state=value>0.5 ? .on : .off}
        }
        let rgb=["bgR","bgG","bgB"]
        if rgb.contains(where:{abs((v[$0] ?? 0)-(old[$0] ?? 0))>0.00001}) {
            geoBackground.color=NSColor(deviceRed:CGFloat(v["bgR"] ?? 0),green:CGFloat(v["bgG"] ?? 0),blue:CGFloat(v["bgB"] ?? 0),alpha:1)
            changed.insert("bgR")
        }
        if !changed.isEmpty {
            if changed.contains("transition") {transitionChanged(transitionSlider)}
            if !changed.isDisjoint(with:["mode","speed","turbulence","scale"]) {
                for i in 0..<3 {updateValue(i)}
                applyLive()
            }
            if !changed.isDisjoint(with:automationPostKeys+["pointer","halftone","ink","shape","grid"]) {postChanged(nil)}
            if changed.contains(where:{$0.hasPrefix("liq")}) {liquidChanged(liquidToggle)}
            if changed.contains(where:{$0.hasPrefix("geo") || $0.hasPrefix("bg") || $0=="depthSource" || $0=="invert"}) {geometryChanged(nil)}
            if changed.contains("rack") || changed.contains(where:{$0.hasPrefix("fx")}) {fxChanged(nil)}
            if changed.contains(where:{$0.hasPrefix("source")}) {
                renderer.visualKind=max(0,min(2,visualSourcePopup.indexOfSelectedItem));cameraChanged(nil)
            }
            presetPopup.selectItem(at:0)
        }
    }
}

final class PerformanceRecorder:NSObject {
    private weak var controls:Controls?
    private var ui:RecordingWorkspace?
    private var timer:Timer?
    private(set) var active=false
    private(set) var armed=false
    private(set) var running=false
    private(set) var dirty=false
    var looping=false
    private(set) var time:Double=0
    private(set) var project:AutomationProject?
    private(set) var saved:[AutomationProject]=[]
    private var savedID:UUID?
    private var lastValues:[String:Float]=[:]
    private var lastTouch:[String:Double]=[:]
    private var updating=false
    private var lastDraw:Double=0
    private var lastPhysical:[String:Float]=[:]
    private var cameraWriter:CameraTakeWriter?
    private(set) var cameraTakeProblem:String?
    var capturingCamera:Bool {cameraWriter != nil}
    var currentCameraInterval:(Double,Double)? {
        guard let writer=cameraWriter else {return nil}
        return (writer.start,max(writer.start,time))
    }
    private var takeFolder:URL {
        ApplicationIdentity.dataDirectory.appendingPathComponent("Video Takes",isDirectory:true)
    }
    var visualName:String {
        if let path=project?.visualFilePath {return URL(fileURLWithPath:path).lastPathComponent}
        let count=project?.cameraTakes?.count ?? 0
        return count>0 ? "\(count) camera take"+(count==1 ? "" : "s") : "No linked video"
    }
    private let fm=FileManager.default
    private var folder:URL {
        ApplicationIdentity.dataDirectory.appendingPathComponent("Projects",isDirectory:true)
    }
    var duration:Double {project?.duration ?? 15}
    var audioReady:Bool {controls?.audioPlayer != nil && controls?.audioURL?.path == project?.audioPath}
    var audioName:String {
        guard let path=project?.audioPath else {return "Choose an audio file"}
        return URL(fileURLWithPath:path).lastPathComponent
    }
    var waveform:AudioAnalysis? {audioReady ? controls?.renderer.audioAnalysis : nil}
    init(controls:Controls) {self.controls=controls;super.init()}
    private func notice(_ title:String,_ information:String) {
        let a=NSAlert();a.messageText=title;a.informativeText=information;a.runModal()
    }
    @discardableResult func start()->Bool {
        if active {return true}
        guard let c=controls,!c.exporting else {return false}
        guard !c.capturePending else {
            notice("Wait for input setup","The camera or microphone is still starting or stopping.");return false
        }
        // Studio's audio clock is always the linked music. Stop the separate
        // live microphone session without stopping the camera or rejecting Studio.
        if c.renderer.microphoneEnabled {
            c.renderer.microphoneEnabled=false;c.capturePending=true
            c.renderer.capture.stop(.audio) {[weak c] in
                guard let c=c else {return}
                c.capturePending=false;c.updateCaptureControls()
                c.captureStatus.stringValue=c.renderer.cameraEnabled ? "Camera live · music soundtrack" : "Music soundtrack"
            }
        }
        c.audioPlayer?.pause();c.audioPlaybackTimer?.invalidate();c.audioPlaybackTimer=nil
        c.renderer.audioIsPlaying=false;c.audioPlayButton.title="PLAY"
        if project==nil {newProjectWithoutPrompt()}
        else if c.audioURL?.path != project?.audioPath || (project?.audioPath != nil && c.audioPlayer==nil) {restoreAudio()}
        active=true;armed=false;running=false;cameraTakeProblem=nil
        restoreVisualFile()
        c.updateCaptureControls()
        _=dockView()
        reloadList()
        seek(time)
        let tick=Timer(timeInterval:1.0/60.0,repeats:true){[weak self] _ in self?.tick()}
        RunLoop.main.add(tick,forMode:.common);timer=tick
        ui?.refresh()
        return true
    }
    func dockView()->NSView {
        if let body=ui {return body}
        let body=RecordingWorkspace(frame:NSRect(x:0,y:0,width:1000,height:380),recorder:self)
        ui=body
        return body
    }
    func updatePlacement(floating:Bool) {ui?.setFloating(floating)}
    func togglePlacement() {controls?.toggleTimelinePlacement(nil)}
    func endSession() {
        guard !busy else {return}
        pause()
        guard confirmDiscard() else {return}
        closeSession()
        controls?.hideRecordingTimeline()
    }
    func closeSession() {
        pause();armed=false;active=false;timer?.invalidate();timer=nil
        controls?.renderer.recordedFrame=nil
        controls?.renderer.liquidSimulation.reset()
        controls?.renderer.frameRenderer.resetHistory()
        controls?.updateCaptureControls()
    }
    func confirmDiscard()->Bool {
        // Finalize any in-progress camera take before deciding whether unsaved
        // changes exist. A camera-only recording is also a project edit.
        pause()
        guard dirty else {return true}
        let a=NSAlert();a.messageText="Save recording project?"
        a.informativeText="Your unsaved automation and camera take references will be lost if discarded. Captured movie files are kept locally."
        a.addButton(withTitle:"Save");a.addButton(withTitle:"Discard");a.addButton(withTitle:"Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn: return saveProject()
        case .alertSecondButtonReturn:
            armed=false;dirty=false
            if let id=savedID {project=readProject(projectURL(id))}
            else {project=nil}
            return true
        default:return false
        }
    }
    func prepareToQuit()->Bool {confirmDiscard()}
    private func newProjectWithoutPrompt() {
        guard let c=controls else {return}
        let d=min(3600,max(0.01,c.audioPlayer?.duration ?? 15))
        project=AutomationProject(name:"Untitled",audioPath:c.audioPlayer == nil ? nil : c.audioURL?.path,duration:d,baseline:c.automationValues(),visualFilePath:c.renderer.visualFileURL?.path)
        savedID=nil;time=0;dirty=false;lastTouch=[:];cameraTakeProblem=nil
    }
    func newProject() {
        guard !busy,confirmDiscard() else {return}
        pause();armed=false;newProjectWithoutPrompt();seek(0);reloadList();ui?.resetSelection()
    }
    var busy:Bool {controls?.exporting==true}
    var exportPercent:Int {Int((controls?.exportProgress ?? 0)*100)}
    var exportActivity:ExportActivity? {controls?.exportActivity}
    func dismissExportActivity() {controls?.dismissExportActivity()}
    func refreshExport() {ui?.refresh()}
    private func readProject(_ url:URL)->AutomationProject? {
        guard let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=80_000_000,
              let data=try? Data(contentsOf:url),let p=try? JSONDecoder().decode(AutomationProject.self,from:data) else {return nil}
        return p.validated()
    }
    private func projectURL(_ id:UUID)->URL {folder.appendingPathComponent(id.uuidString).appendingPathExtension("json")}
    private func reloadList() {
        let urls=(try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? []
        saved=urls.filter{$0.pathExtension=="json"}.compactMap{readProject($0)}.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}
        ui?.refreshProjects(saved,selected:savedID)
    }
    private func requestName(_ current:String)->String? {
        let a=NSAlert();a.messageText="Name your performance";a.addButton(withTitle:"Save");a.addButton(withTitle:"Cancel")
        let f=NSTextField(frame:NSRect(x:0,y:0,width:320,height:30));f.stringValue=current;a.accessoryView=f
        guard a.runModal() == .alertFirstButtonReturn else {return nil}
        let name=f.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(200))
    }
    @discardableResult func saveProject()->Bool {
        guard var p=project else {return false}
        pause();captureChange()
        p=project ?? p
        if savedID==nil || p.name=="Untitled" {
            guard let name=requestName(p.name) else {return false}
            p.name=name
        }
        do {
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
            try encoder.encode(p).write(to:projectURL(p.id),options:.atomic)
            project=p;savedID=p.id;dirty=false;reloadList();ui?.refresh()
            return true
        } catch {notice("Cannot save project",error.localizedDescription);return false}
    }
    func loadProject(_ index:Int) {
        guard !busy,saved.indices.contains(index) else {return}
        let selected=saved[index]
        guard confirmDiscard() else {ui?.refreshProjects(saved,selected:savedID);return}
        install(selected,saved:true)
    }
    private func install(_ p:AutomationProject,saved:Bool) {
        pause();armed=false;project=p;savedID=saved ? p.id : nil;dirty = !saved
        time=0;lastTouch=[:]
        restoreAudio();restoreVisualFile();cameraTakeProblem=nil;seek(0);reloadList();ui?.resetSelection()
    }
    func deleteProject() {
        guard !busy,let id=savedID else {return}
        pause()
        let a=NSAlert();a.messageText="Delete \(project?.name ?? "project")?"
        a.informativeText="The saved automation project will be removed. Source audio, linked video and camera take files are not deleted."
        a.addButton(withTitle:"Delete");a.addButton(withTitle:"Cancel")
        guard a.runModal() == .alertFirstButtonReturn else {return}
        do {try fm.removeItem(at:projectURL(id));newProjectWithoutPrompt();armed=false;seek(0);reloadList();ui?.resetSelection()}
        catch {notice("Cannot delete project",error.localizedDescription)}
    }
    func importProject() {
        guard !busy,confirmDiscard() else {return}
        pause()
        let open=NSOpenPanel();open.allowedContentTypes=[.json];open.allowsMultipleSelection=false;open.canChooseDirectories=false
        guard open.runModal() == .OK,let url=open.url else {return}
        guard var p=readProject(url) else {notice("Invalid performance project","Choose a valid version 1 Error JSON project.");return}
        // Imported files become independent editable projects, never overwrite saved ones.
        p.id=UUID();install(p,saved:false)
    }
    func exportProject() {
        guard !busy,let p=project else {return}
        pause();captureChange()
        let save=NSSavePanel();save.allowedContentTypes=[.json];save.nameFieldStringValue=p.name+".json"
        guard save.runModal() == .OK,let url=save.url else {return}
        do {let e=JSONEncoder();e.outputFormatting=[.prettyPrinted,.sortedKeys];try e.encode(project ?? p).write(to:url,options:.atomic)}
        catch {notice("Cannot export project",error.localizedDescription)}
    }
    private func restoreVisualFile() {
        let path=project?.visualFilePath
        controls?.setVisualFile(path.map{URL(fileURLWithPath:$0)})
    }
    func attachVisualFile(_ url:URL) {
        guard active,!busy,let c=controls,project != nil else {return}
        pause()
        guard var p=project else {return}
        if let previous=p.visualFilePath,previous != url.path {
            let a=NSAlert();a.messageText="Replace the linked video?"
            a.informativeText="The new file will be used for every video-file segment in this project. Camera takes and music are unchanged."
            a.addButton(withTitle:"Replace");a.addButton(withTitle:"Cancel")
            guard a.runModal() == .alertFirstButtonReturn else {return}
        }
        p.visualFilePath=url.path
        // A newly attached source becomes the project source from the start.
        // In an existing source-edited timeline put the change at the playhead.
        if p.tracks["sourceKind"]?.isEmpty != false {
            p.baseline["sourceKind"]=1;p.baseline["sourceMirror"]=0
        } else {
            p.write("sourceKind",time:time,value:1,ramp:false)
            p.write("sourceMirror",time:time,value:0,ramp:false)
        }
        project=p;dirty=true;c.setVisualFile(url);cameraTakeProblem=nil
        apply(at:time);ui?.refresh()
    }
    func visualSelectionChanged(_ kind:Int) {
        guard active,!updating,!busy,!running, var p=project else {return}
        let k=Float(max(0,min(2,kind)))
        if abs(p.value("sourceKind",at:time)-k)>0.0001 {
            if time<0.005 && p.tracks["sourceKind"]?.isEmpty != false {p.baseline["sourceKind"]=k}
            else {p.write("sourceKind",time:time,value:k,ramp:false)}
            project=p;dirty=true
        }
        cameraTakeProblem=nil;apply(at:time);ui?.refresh()
    }
    private func applyVisualPreview(_ f:inout AutomationFrame) {
        // Armed playback captures a new webcam take. Unarmed playback uses the
        // exact recorded interval. Paused regions without a take may audition
        // the live camera, but never become part of offline export.
        f.previewLiveCamera=f.visualKind==2 && controls?.renderer.cameraEnabled==true &&
            (armed || (!running && f.visualSample==nil))
    }
    private func finishCameraTake(at t:Double) {
        guard let writer=cameraWriter else {return}
        cameraWriter=nil
        do {
            if var take=try writer.finish(at:min(duration,max(writer.lastTime,t))),var p=project {
                take.duration=min(take.duration,max(0,p.duration-take.start))
                if take.duration>0 {
                    var takes=p.cameraTakes ?? [];takes.append(take)
                    p.cameraTakes=takes;project=p;dirty=true
                }
            }
        } catch {
            cameraTakeProblem=error.localizedDescription
            controls?.captureStatus.stringValue="Camera take failed: "+error.localizedDescription
        }
    }
    private func captureCameraFrame(at t:Double) {
        guard let c=controls else {return}
        let selected=project?.value("sourceKind",at:t) ?? 0
        guard armed,running,selected==2,c.renderer.cameraEnabled else {
            finishCameraTake(at:t);return
        }
        guard cameraTakeProblem==nil else {return}
        guard let frame=c.renderer.capture.frame() else {
            if let writer=cameraWriter {
                finishCameraTake(at:writer.lastTime+1.0/30.0)
                cameraTakeProblem="Camera disconnected or timed out. Earlier footage was retained."
                c.captureStatus.stringValue=cameraTakeProblem ?? ""
            }
            return
        }
        do {
            if cameraWriter==nil {
                cameraWriter=try CameraTakeWriter(folder:takeFolder,start:t,first:frame)
            }
            try cameraWriter?.append(frame,at:t)
        } catch {
            cameraWriter?.cancel();cameraWriter=nil
            cameraTakeProblem=error.localizedDescription;c.captureStatus.stringValue="Camera take failed: "+error.localizedDescription
        }
    }
    private func restoreAudio() {
        guard let c=controls else {return}
        c.clearAudio()
        guard let path=project?.audioPath else {return}
        let url=URL(fileURLWithPath:path)
        guard fm.fileExists(atPath:path),let player=try? AVAudioPlayer(contentsOf:url),abs(player.duration-duration)<0.25 else {return}
        _=c.installAudio(url)
        c.audioPlayer?.numberOfLoops=0
    }
    func chooseAudio() {
        guard !busy,let c=controls,var p=project else {return}
        pause();p=project ?? p
        let open=NSOpenPanel();open.allowedContentTypes=[.audio];open.canChooseDirectories=false;open.allowsMultipleSelection=false
        guard open.runModal() == .OK,let url=open.url else {return}
        guard let player=try? AVAudioPlayer(contentsOf:url),player.duration>0,player.duration<=3600 else {
            notice("Audio unavailable","Select a playable audio file up to 60 minutes long.");return
        }
        let last=max(p.tracks.values.compactMap{$0.last?.time}.max() ?? 0,p.cameraTakes?.map{$0.end}.max() ?? 0)
        guard last<=player.duration else {notice("Audio is too short","Choose a file long enough to retain all recorded events, or delete later events first.");return}
        guard c.installAudio(url) else {notice("Audio unavailable","The selected file could not be opened.");return}
        p.audioPath=url.path;p.duration=player.duration;project=p;dirty=true
        c.audioPlayer?.numberOfLoops=0
        seek(min(time,duration));ui?.refresh()
    }
    func playPause() {
        guard active,!busy,let c=controls else {return}
        if running {pause();return}
        guard audioReady,let player=c.audioPlayer else {notice("Choose or relink audio","Load the project's soundtrack before playing or recording.");return}
        if time>=duration-0.015 {seek(0)}
        if !armed {apply(at:time)}
        player.currentTime=time;player.numberOfLoops=looping ? -1 : 0
        guard player.play() else {notice("Audio unavailable","Unable to play the file.");return}
        running=true;c.renderer.audioIsPlaying=true;c.audioPlayButton.title="PAUSE"
        cameraTakeProblem=nil
        captureCameraFrame(at:time)
        apply(at:time)
        lastTouch=[:];ui?.refresh()
    }
    func pause() {
        guard let c=controls else {return}
        if running,let player=c.audioPlayer,player.isPlaying {time=min(duration,max(0,player.currentTime))}
        c.audioPlayer?.pause();running=false;c.renderer.audioIsPlaying=false;c.audioPlayButton.title="PLAY"
        finishCameraTake(at:time)
        if active {captureChange();apply(at:time)}
        lastTouch=[:];ui?.refresh()
    }
    func toggleArm() {
        guard active,!busy else {return}
        if armed {captureChange();armed=false;finishCameraTake(at:clock());lastTouch=[:];apply(at:clock())}
        else {
            if !audioReady {notice("Choose or relink audio","Recording requires an audio file.");return}
            armed=true;cameraTakeProblem=nil
            let actual=controls?.automationValues() ?? [:]
            lastValues=project?.values(at:clock()) ?? actual
            lastPhysical=[:];lastTouch=[:]
            captureChange();captureCameraFrame(at:clock());apply(at:clock())
        }
        ui?.refresh()
    }
    func seek(_ position:Double) {
        guard position.isFinite,!busy else {return}
        if running {pause()} // Scrubbing is deliberately a paused editing operation.
        time=min(duration,max(0,position));controls?.audioPlayer?.currentTime=time
        lastTouch=[:]
        controls?.renderer.liquidSimulation.reset()
        // Scrubbing rebuilds a bounded droplet warm-up instead of running
        // thousands of historical GPU frames. Export evaluates from zero.
        controls?.renderer.liquidSimulation.lastTime=max(0,time-2)
        controls?.renderer.frameRenderer.resetHistory()
        lastPhysical=physicalPointer()
        apply(at:time);ui?.refresh()
    }
    func setLoop(_ enabled:Bool) {
        looping=enabled;controls?.audioPlayer?.numberOfLoops=enabled ? -1 : 0
        controls?.audioLoopCheckbox.state=enabled ? .on : .off
        ui?.refresh()
    }
    private func clock()->Double {
        if running,let player=controls?.audioPlayer,player.isPlaying {return min(duration,max(0,player.currentTime))}
        return time
    }
    // Called synchronously after every performance control action; the timer
    // also catches changes from any new controls bound to the same model.
    private func physicalPointer()->[String:Float] {
        guard let view=controls?.host as? InteractiveView else {return [:]}
        return ["pointerX":view.pointer.x,"pointerY":view.pointer.y,
                "pointerDown":view.pointerActive>0.5 ? view.pressed : 0,"pointerActive":view.pointerActive]
    }
    func captureChange() {
        guard active,!updating,!busy,let c=controls,var p=project else {return}
        let now=clock(),v=c.automationValues()
        if !armed {
            // Paused, unarmed edits are auditions; they never rewrite the take.
            guard !running,v != lastValues else {return}
            var audition=p.values(at:now)
            for (k,x) in v {audition[k]=x}
            var f=p.frame(at:now,values:audition)
            if let m=v["mode"],Int32(m) != Int32(p.value("mode",at:now)) {
                f.params.mode=Int32(m);f.params.nextMode=Int32(m);f.params.blend=0
            }
            if let analysis=c.renderer.audioAnalysis,audioReady {
                let b=analysis.at(now);f.params.audioVolume=b.0;f.params.audioBass=b.1;f.params.audioMid=b.2;f.params.audioTreble=b.3
            }
            applyVisualPreview(&f)
            c.renderer.recordedFrame=f;lastValues=v
            return
        }
        var didChange=false
        let physical=physicalPointer()
        for lane in automationLanes {
            let current=v[lane.key] ?? physical[lane.key]
            let old=v[lane.key] != nil ? lastValues[lane.key] : lastPhysical[lane.key]
            guard let value=current,abs(value-(old ?? p.value(lane.key,at:now)))>0.00002 else {continue}
            // Physical coordinates only write while the pointer is over the output.
            if (lane.key=="pointerX" || lane.key=="pointerY") && (physical["pointerActive"] ?? 0)<0.5 {continue}
            let previous=lastTouch[lane.key] ?? -100
            let ramp=running && now>previous && now-previous<0.15 && !lane.discrete
            p.write(lane.key,time:now,value:value,ramp:ramp)
            lastTouch[lane.key]=now;didChange=true
        }
        lastPhysical=physical
        if didChange {
            project=p;dirty=true;time=now;lastValues=v
            apply(at:now);ui?.refresh()
        }
    }
    private func apply(at t:Double) {
        guard let c=controls,let p=project else {return}
        updating=true
        let v=p.values(at:t)
        c.applyAutomationValues(v)
        lastValues=c.automationValues()
        var f=p.frame(at:t,values:v)
        if let analysis=c.renderer.audioAnalysis,audioReady {
            let b=analysis.at(t);f.params.audioVolume=b.0;f.params.audioBass=b.1;f.params.audioMid=b.2;f.params.audioTreble=b.3
        }
        applyVisualPreview(&f)
        c.renderer.audioTime=t;c.renderer.recordedFrame=f
        updating=false
    }
    private func tick() {
        guard active,!busy,let c=controls else {return}
        if running {
            if let player=c.audioPlayer,player.isPlaying {
                let now=player.currentTime
                if now<time-0.25 {
                    finishCameraTake(at:time);lastTouch=[:]
                    c.renderer.liquidSimulation.reset();c.renderer.frameRenderer.resetHistory()
                }
                time=min(duration,max(0,now))
            } else {
                time=duration;finishCameraTake(at:time);running=false;c.renderer.audioIsPlaying=false;c.audioPlayButton.title="PLAY";armed=false
            }
            captureChange();captureCameraFrame(at:time);apply(at:time)
        } else if armed {captureChange()}
        let now=ProcessInfo.processInfo.systemUptime
        if now-lastDraw>0.030 {lastDraw=now;ui?.refresh()}
    }
    func point(_ lane:String,_ id:UUID?)->AutomationPoint? {
        guard let id=id else {return nil}
        return project?.tracks[lane]?.first(where:{$0.id==id})
    }
    @discardableResult func addPoint(_ lane:String,value:Float,ramp:Bool)->UUID? {
        guard !busy,var p=project else {return nil}
        pause()
        p=project ?? p
        let id=p.write(lane,time:time,value:value,ramp:ramp)
        project=p;dirty=true;apply(at:time);ui?.refresh()
        return id
    }
    @discardableResult func editPoint(_ lane:String,id:UUID,time t:Double,value:Float,ramp:Bool)->UUID? {
        guard !busy,var p=project,point(lane,id) != nil else {return nil}
        pause();p=project ?? p
        let id=p.write(lane,time:t,value:value,ramp:ramp,id:id)
        project=p;dirty=true;seek(t);return id
    }
    func removePoint(_ lane:String,id:UUID) {
        guard !busy,var p=project else {return}
        pause();p=project ?? p
        p.remove(lane,id:id);project=p;dirty=true;apply(at:time);ui?.refresh()
    }
    func clearLane(_ lane:String) {
        guard !busy,var p=project else {return}
        pause()
        let a=NSAlert();a.messageText="Clear \(automationByKey[lane]?.name ?? lane) automation?"
        a.addButton(withTitle:"Clear");a.addButton(withTitle:"Cancel")
        guard a.runModal() == .alertFirstButtonReturn else {return}
        p=project ?? p;p.tracks.removeValue(forKey:lane);project=p;dirty=true;apply(at:time);ui?.refresh()
    }
    func refreshVisualPreview() {if active && !running && !busy {apply(at:time)}}
    func chooseVideoSource() {controls?.chooseVisualMovie(nil)}
    func exportVideo() {
        guard !busy,audioReady else {notice("Audio missing","Relink the soundtrack before exporting the recording.");return}
        pause();armed=false;controls?.exportVideo(NSButton())
    }
}

// MARK: - Touch-sized transport and editable automation timeline
private let recRed=NSColor(deviceRed:1,green:0.30,blue:0.35,alpha:1)
private let recBlue=NSColor(deviceRed:0.40,green:0.66,blue:1,alpha:1)
private func recClock(_ seconds:Double)->String {
    let ms=Int(max(0,seconds)*1000)
    return String(format:"%02d:%02d.%03d",ms/60000,(ms/1000)%60,ms%1000)
}
private func recText(_ s:String,_ rect:NSRect,_ color:NSColor=liveMuted,_ size:CGFloat=12,_ weight:NSFont.Weight = .medium) {
    let style=NSMutableParagraphStyle();style.lineBreakMode = .byTruncatingTail
    (s as NSString).draw(in:rect,withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color,.paragraphStyle:style])
}
private class RecordingSurface:NSView {
    override var isFlipped:Bool {true}
    weak var recorder:PerformanceRecorder?
    var rangeStart:Double=0
    var rangeDuration:Double=15
    let gutter:CGFloat=180
    var chartWidth:CGFloat {max(1,bounds.width-gutter-12)}
    func x(_ time:Double)->CGFloat {gutter+CGFloat((time-rangeStart)/max(0.001,rangeDuration))*chartWidth}
    func t(_ x:CGFloat)->Double {min(recorder?.duration ?? 15,max(0,rangeStart+Double((x-gutter)/chartWidth)*rangeDuration))}
    func line(_ x1:CGFloat,_ y1:CGFloat,_ x2:CGFloat,_ y2:CGFloat,_ color:NSColor,_ width:CGFloat=1) {
        color.setStroke();let path=NSBezierPath();path.lineWidth=width;path.move(to:NSPoint(x:x1,y:y1));path.line(to:NSPoint(x:x2,y:y2));path.stroke()
    }
    func gridLines(_ top:CGFloat,_ bottom:CGFloat,labels:Bool) {
        let target=max(1,Double(chartWidth)/105)
        let raw=rangeDuration/target
        let scale=pow(10,floor(log10(max(0.001,raw))))
        let step=([1.0,2,5,10].first(where:{$0*scale>=raw}) ?? 10)*scale
        var tick=ceil(rangeStart/step)*step
        var n=0
        while tick<=rangeStart+rangeDuration+0.0001 && n<200 {
            let px=x(tick)
            line(px,top,px,bottom,NSColor(white:1,alpha:0.085))
            if labels {recText(recClock(tick),NSRect(x:px+4,y:top+2,width:100,height:20),liveMuted,11)}
            tick+=step;n+=1
        }
    }
    func playhead(_ top:CGFloat,_ bottom:CGFloat) {
        guard let r=recorder,r.time>=rangeStart,r.time<=rangeStart+rangeDuration else {return}
        let px=x(r.time)
        line(px,top,px,bottom,r.armed ? recRed : liveAccent,2)
    }
}
private final class RecordingWave:RecordingSurface {
    private weak var cachedAnalysis:AudioAnalysis?
    private var cachedStart:Double = -1
    private var cachedSpan:Double = -1
    private var cachedWidth:CGFloat = -1
    private var cachedWave:NSBezierPath?
    override func draw(_ dirtyRect:NSRect) {
        liveCardColor.setFill();NSBezierPath(rect:bounds).fill()
        recText("AUDIO",NSRect(x:14,y:6,width:gutter-24,height:20),.white,12,.bold)
        recText(recorder?.audioName ?? "",NSRect(x:14,y:27,width:gutter-24,height:24),liveMuted,12)
        recText("VIDEO",NSRect(x:14,y:62,width:68,height:21),.white,12,.bold)
        recText(recorder?.visualName ?? "",NSRect(x:82,y:62,width:gutter-88,height:21),liveMuted,11)
        let chart=NSRect(x:gutter,y:0,width:chartWidth,height:bounds.height)
        NSGraphicsContext.saveGraphicsState();NSBezierPath(rect:chart).addClip()
        gridLines(0,bounds.height,labels:true)
        let centre:CGFloat=40,amp:CGFloat=18
        if let analysis=recorder?.waveform {
            if cachedAnalysis !== analysis || cachedStart != rangeStart || cachedSpan != rangeDuration || cachedWidth != chartWidth || cachedWave==nil {
            let path=NSBezierPath();path.lineWidth=1.5
            let columns=max(1,Int(chartWidth/2))
            for i in 0..<columns {
                let start=rangeStart+rangeDuration*Double(i)/Double(columns)
                let end=rangeStart+rangeDuration*Double(i+1)/Double(columns)
                let lo=max(0,min(analysis.bands.count-1,Int(start/analysis.step)))
                let hi=max(lo,min(analysis.bands.count-1,Int(end/analysis.step)))
                var peak:Float=0
                // Max-pool each screen column, bounded by the sample count.
                if !analysis.bands.isEmpty {for j in lo...hi {peak=max(peak,analysis.bands[j].0)}}
                let px=gutter+CGFloat(i)*chartWidth/CGFloat(columns)+1
                let h=max(1,CGFloat(min(1,peak))*amp)
                path.move(to:NSPoint(x:px,y:centre-h));path.line(to:NSPoint(x:px,y:centre+h))
            }
            cachedAnalysis=analysis;cachedStart=rangeStart;cachedSpan=rangeDuration;cachedWidth=chartWidth;cachedWave=path
            }
            recBlue.withAlphaComponent(0.9).setStroke();cachedWave?.stroke()
        } else {cachedAnalysis=nil;cachedWave=nil;recText("Audio not linked",NSRect(x:gutter+12,y:30,width:chartWidth-24,height:20),liveMuted,14)}
        // A source strip follows the same timeline clock as the soundtrack.
        // File intervals are cyan; captured raw camera clips are violet.
        let rowY:CGFloat=64
        NSColor(white:1,alpha:0.09).setFill();NSBezierPath(rect:NSRect(x:gutter,y:rowY,width:chartWidth,height:24)).fill()
        if let p=recorder?.project {
            let marks=([0.0]+(p.tracks["sourceKind"] ?? []).map{$0.time}+[p.duration]).sorted()
            if p.visualFilePath != nil {
                for i in 0..<max(0,marks.count-1) where p.value("sourceKind",at:marks[i])==1 {
                    let a=max(rangeStart,marks[i]),b=min(rangeStart+rangeDuration,marks[i+1])
                    if b>a {liveAccent.withAlphaComponent(0.55).setFill();NSBezierPath(rect:NSRect(x:x(a),y:rowY+2,width:max(1,x(b)-x(a)),height:20)).fill()}
                }
            }
            let violet=NSColor(deviceRed:0.67,green:0.40,blue:0.96,alpha:0.85)
            for take in p.cameraTakes ?? [] {
                let a=max(rangeStart,take.start),b=min(rangeStart+rangeDuration,take.end)
                if b>a {
                    violet.setFill();NSBezierPath(rect:NSRect(x:x(a),y:rowY+2,width:max(1,x(b)-x(a)),height:20)).fill()
                }
            }
            if let interval=recorder?.currentCameraInterval {
                let a=max(rangeStart,interval.0),b=min(rangeStart+rangeDuration,interval.1)
                if b>a {recRed.setFill();NSBezierPath(rect:NSRect(x:x(a),y:rowY+2,width:max(1,x(b)-x(a)),height:20)).fill()}
            }
        }
        playhead(0,bounds.height)
        NSGraphicsContext.restoreGraphicsState()
    }
    override func mouseDown(with event:NSEvent) {move(event)}
    override func mouseDragged(with event:NSEvent) {move(event)}
    private func move(_ event:NSEvent) {
        let p=convert(event.locationInWindow,from:nil)
        if p.x>=gutter {recorder?.seek(t(p.x))}
    }
}
private final class RecordingTracks:RecordingSurface {
    var lanes:[AutomationLane]=[]
    var selectedKey="mode"
    var selectedID:UUID?
    let rowHeight:CGFloat=48
    var onSelect:((String,UUID?)->Void)?
    var onMove:((String,UUID,Double)->Void)?
    private var drag:(String,UUID)?
    private var dragPosition:Double?
    override func draw(_ dirtyRect:NSRect) {
        liveBackground.setFill();NSBezierPath(rect:dirtyRect).fill()
        guard let project=recorder?.project,!lanes.isEmpty else {return}
        let first=max(0,Int(dirtyRect.minY/rowHeight))
        let last=min(lanes.count-1,Int(dirtyRect.maxY/rowHeight))
        guard first<=last else {return}
        for index in first...last {
            let lane=lanes[index],top=CGFloat(index)*rowHeight
            let row=NSRect(x:0,y:top,width:bounds.width,height:rowHeight-1)
            (lane.key==selectedKey ? livePadColor : liveCardColor.withAlphaComponent(index%2==0 ? 0.78 : 0.48)).setFill();NSBezierPath(rect:row).fill()
            let points=project.tracks[lane.key] ?? []
            recText(lane.name,NSRect(x:14,y:top+6,width:gutter-25,height:19),.white,13,.semibold)
            recText(lane.group+"  ·  "+String(points.count),NSRect(x:14,y:top+26,width:gutter-25,height:16),liveMuted,11)
            let chart=NSRect(x:gutter,y:top,width:chartWidth,height:rowHeight)
            NSGraphicsContext.saveGraphicsState();NSBezierPath(rect:chart).addClip()
            gridLines(top,top+rowHeight,labels:false)
            func y(_ value:Float)->CGFloat {
                top+rowHeight-8-CGFloat((value-lane.lo)/max(0.00001,lane.hi-lane.lo))*(rowHeight-16)
            }
            let lo=max(0,AutomationProject.upperBound(points,rangeStart)-1)
            let hi=min(points.count,AutomationProject.upperBound(points,rangeStart+rangeDuration)+1)
            let path=NSBezierPath();path.lineWidth=1.5
            path.move(to:NSPoint(x:gutter,y:y(project.value(lane.key,at:rangeStart))))
            var prev=project.value(lane.key,at:rangeStart),lastPixel:CGFloat = -100
            if lo<hi {
                var lastCurvePixel:CGFloat = -100
                for p in points[lo..<hi] where p.time>=rangeStart && p.time<=rangeStart+rangeDuration {
                    let px=x(p.time)
                    if px-lastCurvePixel<0.8 {prev=p.value;continue}
                    if !p.ramp {path.line(to:NSPoint(x:px,y:y(prev)))}
                    path.line(to:NSPoint(x:px,y:y(p.value)));prev=p.value;lastCurvePixel=px
                }
            }
            path.line(to:NSPoint(x:gutter+chartWidth,y:y(project.value(lane.key,at:rangeStart+rangeDuration))))
            liveAccent.withAlphaComponent(0.75).setStroke();path.stroke()
            if lo<hi {
                for p in points[lo..<hi] where p.time>=rangeStart && p.time<=rangeStart+rangeDuration {
                    let px=x(p.time),selected=lane.key==selectedKey && p.id==selectedID
                    if !selected && px-lastPixel<3 {continue}
                    lastPixel=px
                    let cy=y(p.value),radius:CGFloat=selected ? 6 : 3.5
                    let diamond=NSBezierPath();diamond.move(to:NSPoint(x:px,y:cy-radius));diamond.line(to:NSPoint(x:px+radius,y:cy))
                    diamond.line(to:NSPoint(x:px,y:cy+radius));diamond.line(to:NSPoint(x:px-radius,y:cy));diamond.close()
                    (selected ? NSColor.white : liveAccent).setFill();diamond.fill()
                }
            }
            if let drag=drag,drag.0==lane.key,let d=dragPosition {line(x(d),top,x(d),top+rowHeight,.white,2)}
            playhead(top,top+rowHeight)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    override func mouseDown(with event:NSEvent) {
        guard let r=recorder,let project=r.project else {return}
        let p=convert(event.locationInWindow,from:nil),i=Int(p.y/rowHeight)
        guard lanes.indices.contains(i) else {return}
        let lane=lanes[i]
        if p.x<gutter {onSelect?(lane.key,nil);return}
        let time=t(p.x),points=project.tracks[lane.key] ?? []
        let upper=AutomationProject.upperBound(points,time)
        // Horizontal hit area is intentionally generous for pointer/touch use.
        let candidates=[upper-1,upper].filter{points.indices.contains($0)}
        let nearest=candidates.min{abs(points[$0].time-time)<abs(points[$1].time-time)}
        if let index=nearest,abs(x(points[index].time)-p.x)<=12 {
            let point=points[index];r.seek(point.time);onSelect?(lane.key,point.id);drag=(lane.key,point.id);dragPosition=point.time
        } else {r.seek(time);onSelect?(lane.key,nil)}
        needsDisplay=true
    }
    override func mouseDragged(with event:NSEvent) {
        let p=convert(event.locationInWindow,from:nil)
        if drag != nil {dragPosition=t(p.x);needsDisplay=true}
        else {recorder?.seek(t(p.x))}
    }
    override func mouseUp(with event:NSEvent) {
        if let drag=drag,let time=dragPosition,let old=recorder?.point(drag.0,drag.1),abs(old.time-time)>0.0001 {onMove?(drag.0,drag.1,time)}
        drag=nil;dragPosition=nil;needsDisplay=true
    }
}
private final class RecordingWorkspace:NSView {
    override var isFlipped:Bool {true}
    weak var recorder:PerformanceRecorder?
    private let projectInfo=liveLabel("",12)
    private let timeLabel=liveLabel("00:00.000",16,.semibold)
    private let selectedLabel=liveLabel("Shader",13,.semibold)
    private let projectPopup=NSPopUpButton()
    private let filter=NSPopUpButton()
    private let zoom=NSSlider(value:1,minValue:1,maxValue:32,target:nil,action:nil)
    private let pan=NSSlider(value:0,minValue:0,maxValue:1,target:nil,action:nil)
    private let valueSlider=NSSlider(value:0,minValue:0,maxValue:1,target:nil,action:nil)
    private let pointTime=NSTextField(string:"0.000")
    private let pointValue=NSTextField(string:"0.00")
    private let wave=RecordingWave(frame:.zero)
    private let tracks=RecordingTracks(frame:.zero)
    private let scroll=NSScrollView(frame:.zero)
    private let exportActivityView=ExportActivityView(frame:.zero)
    private var floating=true
    private var projectButtons:[LivePadButton]=[]
    private let exitRecording=LivePadButton("Exit",titleSize:13)
    private let placement=LivePadButton("Dock",titleSize:13)
    private var transport:[LivePadButton]=[]
    private var editorButtons:[LivePadButton]=[]
    private var ramp=false
    private var key="mode"
    private var pointID:UUID?
    private var lastEditorID:UUID?
    private var editorEditing=false
    private let zoomLabel=liveLabel("Zoom",12)
    private let panLabel=liveLabel("View",12)
    init(frame:NSRect,recorder:PerformanceRecorder) {
        self.recorder=recorder;super.init(frame:frame)
        wantsLayer=true;layer?.backgroundColor=liveBackground.cgColor
        appearance=NSAppearance(named:.darkAqua)
        for v in [projectInfo,timeLabel,selectedLabel,projectPopup,filter,zoom,pan,valueSlider,pointTime,pointValue,wave,scroll,zoomLabel,panLabel,exitRecording,placement] as [NSView] {addSubview(v)}
        addSubview(exportActivityView)
        exportActivityView.onDismiss={ [weak recorder] in recorder?.dismissExportActivity() }
        projectInfo.textColor=liveMuted
        timeLabel.font=NSFont.monospacedDigitSystemFont(ofSize:15,weight:.medium)
        placement.onTap={ [weak recorder] _ in recorder?.togglePlacement() }
        exitRecording.onTap={ [weak recorder] _ in recorder?.endSession() }
        exitRecording.toolTip="Leave recording mode, keeping or saving the current project"
        pointTime.font=NSFont.monospacedDigitSystemFont(ofSize:14,weight:.medium)
        pointValue.font=pointTime.font
        pointTime.toolTip="Selected event time in seconds";pointValue.toolTip="Selected parameter value"
        pointTime.target=self;pointTime.action=#selector(commitEditor(_:))
        pointValue.target=self;pointValue.action=#selector(commitEditor(_:))
        projectPopup.target=self;projectPopup.action=#selector(loadSelection(_:))
        filter.addItems(withTitles:["Recorded tracks","All parameters","Motion","Colour","Halftone","3D","Liquid","Post FX","Video"])
        filter.selectItem(at:1);filter.target=self;filter.action=#selector(filterChanged(_:))
        for s in [zoom,pan] {s.target=self;s.action=#selector(viewChanged(_:));s.isContinuous=true}
        valueSlider.target=self;valueSlider.action=#selector(valueChanged(_:));valueSlider.isContinuous=true
        wave.recorder=recorder;tracks.recorder=recorder
        scroll.drawsBackground=false;scroll.borderType = .noBorder;scroll.hasVerticalScroller=true;scroll.scrollerStyle = .overlay
        scroll.documentView=tracks
        projectButtons=[
            LivePadButton("New",titleSize:13,onTap:{[weak recorder] _ in recorder?.newProject()}),
            LivePadButton("Save",titleSize:13,onTap:{[weak recorder] _ in _=recorder?.saveProject()}),
            LivePadButton("Delete",titleSize:13,onTap:{[weak recorder] _ in recorder?.deleteProject()}),
            LivePadButton("Import",titleSize:13,onTap:{[weak recorder] _ in recorder?.importProject()}),
            LivePadButton("Export",titleSize:13,onTap:{[weak recorder] _ in recorder?.exportProject()}),
            LivePadButton("Audio",titleSize:13,onTap:{[weak recorder] _ in recorder?.chooseAudio()}),
            LivePadButton("Source",titleSize:13,onTap:{[weak recorder] _ in recorder?.chooseVideoSource()}),
            LivePadButton("Video…",titleSize:13,onTap:{[weak recorder] _ in recorder?.exportVideo()})]
        transport=[
            LivePadButton("|◀",titleSize:13,onTap:{[weak recorder] _ in recorder?.seek(0)}),
            LivePadButton("−5s",titleSize:13,onTap:{[weak recorder] _ in if let r=recorder {r.seek(r.time-5)}}),
            LivePadButton("▶ Play",tint:livePlayTint,titleSize:18,prominent:true,onTap:{[weak recorder] _ in recorder?.playPause()}),
            LivePadButton("+5s",titleSize:13,onTap:{[weak recorder] _ in if let r=recorder {r.seek(r.time+5)}}),
            LivePadButton("▶|",titleSize:13,onTap:{[weak recorder] _ in if let r=recorder {r.seek(r.duration)}}),
            LivePadButton("● Record",tint:recRed,titleSize:18,prominent:true,onTap:{[weak recorder] _ in recorder?.toggleArm()}),
            LivePadButton("Loop",titleSize:13,onTap:{[weak recorder] _ in if let r=recorder {r.setLoop(!r.looping)}})]
        editorButtons=[
            LivePadButton("Add key",titleSize:13,onTap:{[weak self] _ in self?.addKey()}),
            LivePadButton("Hold",titleSize:13,onTap:{[weak self] _ in self?.toggleRamp()}),
            LivePadButton("Delete key",titleSize:13,onTap:{[weak self] _ in self?.deleteKey()}),
            LivePadButton("Clear",titleSize:13,onTap:{[weak self] _ in self?.clearTrack()})]
        for b in projectButtons+transport+editorButtons {addSubview(b)}
        let hints=["New project","Save project","Delete saved project","Import project JSON","Export project JSON","Choose or relink soundtrack","Choose or relink visual movie file","Export recording video: settings, codec and quality"]
        for (i,b) in projectButtons.enumerated() {b.toolTip=hints[i]}
        editorButtons[3].toolTip="Clear all keyframes in this track"
        tracks.onSelect={ [weak self] k,id in
            guard let self=self else {return};self.key=k;self.pointID=id;self.lastEditorID=nil;self.refresh()
        }
        tracks.onMove={ [weak self] k,id,t in
            guard let self=self,let p=self.recorder?.point(k,id) else {return}
            self.pointID=self.recorder?.editPoint(k,id:id,time:t,value:p.value,ramp:p.ramp);self.refresh()
        }
        resetSelection()
    }
    required init?(coder:NSCoder) {fatalError("Programmatic UI")}
    override func setFrameSize(_ size:NSSize) {super.setFrameSize(size);needsLayout=true}
    override func layout() {
        super.layout()
        let w=bounds.width,h=bounds.height
        let margin:CGFloat=12,gap:CGFloat=6,row:CGFloat=32
        let usable=max(1,w-2*margin)
        // First strip: project management. All actions stay visible at 820 pt.
        let selectorWidth=min(230,max(138,usable*0.21))
        projectPopup.frame=NSRect(x:margin,y:6,width:selectorWidth,height:row)
        let actionCount=CGFloat(projectButtons.count+2)
        let projectWidth=max(1,(usable-selectorWidth-gap*actionCount)/actionCount)
        for (i,b) in projectButtons.enumerated() {
            b.frame=NSRect(x:margin+selectorWidth+gap+CGFloat(i)*(projectWidth+gap),y:6,width:projectWidth,height:row)
        }
        placement.frame=NSRect(x:margin+selectorWidth+gap+CGFloat(projectButtons.count)*(projectWidth+gap),y:6,width:projectWidth,height:row)
        exitRecording.frame=NSRect(x:margin+selectorWidth+gap+CGFloat(projectButtons.count+1)*(projectWidth+gap),y:6,width:projectWidth,height:row)
        // Primary transport: wide, colour-coded Play and Record, compact navigation.
        let timeWidth=min(195,max(155,usable*0.22))
        let total=max(1,usable-timeWidth-gap*7)
        let primaryWidth=min(205,max(125,total*0.245))
        let smallWidth=max(1,(total-2*primaryWidth)/5)
        var transportX=margin
        for (i,b) in transport.enumerated() {
            let primary=i==2 || i==5
            let width=primary ? primaryWidth : smallWidth
            b.frame=NSRect(x:transportX,y:primary ? 43 : 49,width:width,height:primary ? 46 : 34)
            transportX+=width+gap
        }
        timeLabel.frame=NSRect(x:w-margin-timeWidth,y:53,width:timeWidth,height:25)
        let activityHeight:CGFloat=exportActivityView.isHidden ? 0 : ExportActivityView.height+6
        if !exportActivityView.isHidden {
            exportActivityView.frame=NSRect(x:margin,y:94,width:usable,height:ExportActivityView.height)
        }
        let filterY:CGFloat=96+activityHeight
        // Third strip: track filter, zoom, horizontal pan, and project name.
        let filterWidth=min(200,max(135,usable*0.22))
        let infoWidth=min(240,max(118,usable*0.23))
        let sliderWidth=max(30,(usable-filterWidth-infoWidth-115)/2)
        filter.frame=NSRect(x:margin,y:filterY,width:filterWidth,height:27)
        var x=margin+filterWidth+8
        zoomLabel.frame=NSRect(x:x,y:filterY+4,width:44,height:20);x+=44
        zoom.frame=NSRect(x:x,y:filterY-1,width:sliderWidth,height:28);x+=sliderWidth+8
        panLabel.frame=NSRect(x:x,y:filterY+4,width:40,height:20);x+=40
        pan.frame=NSRect(x:x,y:filterY-1,width:sliderWidth,height:28);x+=sliderWidth+8
        projectInfo.frame=NSRect(x:x,y:filterY+4,width:max(1,w-margin-x),height:20)
        // Preserve room for tracks even at minimum height while exporting.
        let waveTop=filterY+32
        let waveHeight:CGFloat=exportActivityView.isHidden ? 92 : 68
        wave.frame=NSRect(x:margin,y:waveTop,width:usable,height:waveHeight)
        let tracksTop=waveTop+waveHeight+3
        let editorY=max(tracksTop+1,h-43)
        scroll.frame=NSRect(x:margin,y:tracksTop,width:usable,height:max(1,editorY-tracksTop-4))
        // One compact editing row, no extra inspector or third window.
        let selectedWidth=min(158,max(112,usable*0.16))
        let fieldWidth:CGFloat=65
        let editButtonWidth=min(100,max(67,usable*0.104))
        selectedLabel.frame=NSRect(x:margin,y:editorY+6,width:selectedWidth,height:24)
        x=margin+selectedWidth+gap
        pointTime.frame=NSRect(x:x,y:editorY+5,width:fieldWidth,height:26);x+=fieldWidth+gap
        pointValue.frame=NSRect(x:x,y:editorY+5,width:fieldWidth,height:26);x+=fieldWidth+gap
        let sliderEnd=w-margin-4*editButtonWidth-4*gap
        valueSlider.frame=NSRect(x:x,y:editorY+3,width:max(1,sliderEnd-x),height:30)
        for (i,b) in editorButtons.enumerated() {
            b.frame=NSRect(x:sliderEnd+gap+CGFloat(i)*(editButtonWidth+gap),y:editorY+2,width:editButtonWidth,height:32)
        }
        resizeTracks();updateRange()
    }
    func setFloating(_ floating:Bool) {
        self.floating=floating
        exportActivityView.update(floating ? recorder?.exportActivity : nil)
        placement.present(floating ? "Dock" : "Float")
        placement.toolTip=floating ? "Dock the timeline below performance controls" : "Detach timeline into its own window"
        needsLayout=true
    }
    private func resizeTracks() {
        tracks.setFrameSize(NSSize(width:scroll.contentSize.width,height:max(scroll.contentSize.height,CGFloat(tracks.lanes.count)*tracks.rowHeight)))
        if abs(wave.frame.width-tracks.frame.width)>0.1 {var r=wave.frame;r.size.width=tracks.frame.width;wave.frame=r}
    }
    func refreshProjects(_ projects:[AutomationProject],selected:UUID?) {
        projectPopup.removeAllItems();projectPopup.addItem(withTitle:"Saved projects…")
        projectPopup.addItems(withTitles:projects.map{$0.name})
        if let id=selected,let i=projects.firstIndex(where:{$0.id==id}) {projectPopup.selectItem(at:i+1)} else {projectPopup.selectItem(at:0)}
    }
    @objc private func loadSelection(_ sender:NSPopUpButton) {if sender.indexOfSelectedItem>0 {recorder?.loadProject(sender.indexOfSelectedItem-1)}}
    @objc private func filterChanged(_ sender:NSPopUpButton) {updateLanes();scroll.contentView.scroll(to:.zero);refresh()}
    private func updateLanes() {
        let selection=filter.indexOfSelectedItem
        let groups=["Motion","Colour","Halftone","3D","Liquid","Post FX","Video"]
        let list:[AutomationLane]
        if selection==0 {list=automationLanes.filter{recorder?.project?.tracks[$0.key]?.isEmpty==false || $0.key==key}}
        else if selection>=2 && selection-2<groups.count {list=automationLanes.filter{$0.group==groups[selection-2]}}
        else {list=automationLanes.sorted {a,b in
            let ai=groups.firstIndex(of:a.group) ?? 0,bi=groups.firstIndex(of:b.group) ?? 0
            if ai != bi {return ai<bi}
            return (automationLanes.firstIndex(where:{$0.key==a.key}) ?? 0)<(automationLanes.firstIndex(where:{$0.key==b.key}) ?? 0)
        }}
        if tracks.lanes.map({$0.key}) != list.map({$0.key}) {
            tracks.lanes=list;resizeTracks()
        }
        if !list.contains(where:{$0.key==key}),let first=list.first {key=first.key;pointID=nil}
    }
    @objc private func viewChanged(_ sender:NSSlider) {updateRange()}
    private func updateRange() {
        guard let r=recorder else {return}
        let span=r.duration/max(1,zoom.doubleValue)
        let start=pan.doubleValue*max(0,r.duration-span)
        wave.rangeStart=start;wave.rangeDuration=span;tracks.rangeStart=start;tracks.rangeDuration=span
        zoomLabel.stringValue=String(format:"%.1f×",zoom.doubleValue)
        pan.isEnabled=zoom.doubleValue>1.001
        wave.needsDisplay=true;tracks.needsDisplay=true
    }
    func resetSelection() {
        key="mode";pointID=nil;lastEditorID=nil;zoom.doubleValue=1;pan.doubleValue=0
        updateLanes();refresh();needsLayout=true
    }
    func refresh() {
        guard let r=recorder else {return}
        if exportActivityView.update(floating ? r.exportActivity : nil) {needsLayout=true;layoutSubtreeIfNeeded()}
        let p=r.project
        projectInfo.stringValue=r.cameraTakeProblem != nil ? "Camera take failed" : (p?.name ?? "Untitled")+(r.dirty ? "  • Unsaved" : "")
        projectInfo.toolTip=r.cameraTakeProblem ?? p?.name
        timeLabel.stringValue=recClock(r.time)+" / "+recClock(r.duration)
        timeLabel.toolTip=r.audioReady ? r.audioName : "Audio not linked · "+r.audioName
        exitRecording.isEnabled = !r.busy
        transport[2].present(r.running ? "Ⅱ Pause" : "▶ Play",selected:r.running,enabled:r.audioReady && !r.busy)
        transport[5].present(r.armed ? (r.running ? "● Recording" : "● Armed") : "● Record",selected:r.armed,enabled:r.audioReady && !r.busy)
        transport[2].toolTip=r.running ? "Pause playback or recording" : "Play the timeline"
        transport[5].toolTip=r.armed ? "Disarm recording" : "Arm recording; press Play to begin"
        transport[6].present("Loop",selected:r.looping,enabled:!r.busy)
        for (i,b) in transport.enumerated() where i != 2 && i != 5 && i != 6 {b.isEnabled = !r.busy}
        projectButtons[2].isEnabled=projectPopup.indexOfSelectedItem>0 && !r.busy
        projectButtons[7].present(r.busy ? "\(r.exportPercent)%" : "Video…",enabled:r.audioReady && !r.busy)
        for i in [0,1,3,4,5,6] {projectButtons[i].isEnabled = !r.busy}
        projectPopup.isEnabled = !r.busy
        updateLanes()
        if abs(tracks.rangeDuration-r.duration/max(1,zoom.doubleValue))>0.0001 {updateRange()}
        // Follow the transport only while playing; manual pan remains free when paused.
        if r.running,zoom.doubleValue>1.001,r.time>tracks.rangeStart+tracks.rangeDuration {
            pan.doubleValue=min(1,max(0,r.time/max(0.001,r.duration-tracks.rangeDuration)));updateRange()
        }
        let point=r.point(key,pointID)
        if point==nil {pointID=nil}
        let lane=automationByKey[key] ?? automationLanes[0]
        selectedLabel.stringValue=lane.name+(point==nil ? "  ·  New key" : "  ·  Keyframe")
        valueSlider.minValue=Double(lane.lo);valueSlider.maxValue=Double(lane.hi)
        let v=point?.value ?? p?.value(key,at:r.time) ?? lane.initial
        if !editorEditing && pointValue.currentEditor()==nil && pointTime.currentEditor()==nil {
            valueSlider.doubleValue=Double(v)
            pointValue.stringValue=lane.discrete ? String(Int(v)) : String(format:"%.3f",v)
            pointTime.stringValue=String(format:"%.3f",point?.time ?? r.time)
        }
        if let point=point {ramp=point.ramp}
        else if lane.discrete {ramp=false}
        editorButtons[0].present("Add key",enabled:!r.busy)
        editorButtons[1].present(ramp ? "Linear" : "Hold",selected:ramp,enabled:!lane.discrete && !r.busy)
        editorButtons[2].present("Delete key",enabled:point != nil && !r.busy)
        editorButtons[3].present("Clear",enabled:p?.tracks[key]?.isEmpty==false && !r.busy)
        valueSlider.isEnabled = !r.busy;pointTime.isEnabled = !r.busy;pointValue.isEnabled = !r.busy
        tracks.selectedKey=key;tracks.selectedID=pointID
        wave.needsDisplay=true;tracks.needsDisplay=true
    }
    @objc private func valueChanged(_ slider:NSSlider) {
        guard let r=recorder,let lane=automationByKey[key] else {return}
        let v=lane.clamp(Float(slider.doubleValue))
        editorEditing=true
        if let id=pointID,let p=r.point(key,id) {pointID=r.editPoint(key,id:id,time:p.time,value:v,ramp:ramp)}
        else {pointID=r.addPoint(key,value:v,ramp:ramp)}
        pointValue.stringValue=String(format:"%.3f",v);editorEditing=false;refresh()
    }
    @objc private func commitEditor(_ sender:NSTextField) {
        guard let r=recorder,let t=Double(pointTime.stringValue),t.isFinite,let v=Float(pointValue.stringValue),v.isFinite else {refresh();return}
        if let id=pointID {pointID=r.editPoint(key,id:id,time:t,value:v,ramp:ramp)}
        else {r.seek(t);pointID=r.addPoint(key,value:v,ramp:ramp)}
        refresh()
    }
    private func addKey() {
        guard let r=recorder else {return}
        pointID=r.addPoint(key,value:Float(valueSlider.doubleValue),ramp:ramp);refresh()
    }
    private func toggleRamp() {
        guard let r=recorder,automationByKey[key]?.discrete==false else {return}
        ramp = !ramp
        if let id=pointID,let p=r.point(key,id) {pointID=r.editPoint(key,id:id,time:p.time,value:p.value,ramp:ramp)}
        refresh()
    }
    private func deleteKey() {if let id=pointID {recorder?.removePoint(key,id:id);pointID=nil;refresh()}}
    private func clearTrack() {recorder?.clearLane(key);pointID=nil;refresh()}
}

final class LiveWindow: NSWindow {
    override var canBecomeKey: Bool {true}
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let delegate = NSApp.delegate as? AppDelegate {
            let modifiers = event.modifierFlags.intersection([.command,.control,.option,.shift])
            let editing = firstResponder is NSTextView
            if modifiers.isEmpty && (event.keyCode == 53 || ((event.keyCode == 4 || event.keyCode == 1) && !editing)) {
                if !event.isARepeat { delegate.controls?.toggleUI(nil) }
                return
            }
            if modifiers.isEmpty && !editing, let controls = delegate.controls,
               let key = event.charactersIgnoringModifiers {
                switch key {
                case " ":
                    if controls.recorder.active {
                        if !event.isARepeat {controls.recorder.playPause()}
                        return
                    }
                case "r", "R":
                    if !event.isARepeat {controls.showRecording(nil)}
                    return
                case "d", "D":
                    if !event.isARepeat {controls.toggleDetached(nil)}
                    return
                case "[", "]":
                    if !event.isARepeat { controls.stepPreset(key == "[" ? -1 : 1) }
                    return
                case "1", "2", "3", "4", "5", "6", "7", "8", "9":
                    if !event.isARepeat, let number = Int(key) {
                        controls.selectEffectByKeyboard(number - 1)
                    }
                    return
                default: break
                }
            }
        }
        super.sendEvent(event)
    }
}
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: LiveWindow!
    var renderer: Renderer!
    var controls: Controls?
    var allowTermination = false
#if ERROR_SPARKLE
    private var updaterController: SPUStandardUpdaterController?
    private var updateWaitTimer: Timer?
    private var pendingUpdateInstall: (() -> Void)?
    @objc private func resumePendingUpdate(_ timer: Timer) {
        guard !updateBusy else {return}
        timer.invalidate()
        updateWaitTimer = nil
        let install = pendingUpdateInstall
        pendingUpdateInstall = nil
        install?()
    }
    // Do not let automatic checks interrupt a performance or export.
    fileprivate var updateBusy: Bool {
        guard let c = controls else { return false }
        return c.exporting || c.snapshotBusy || c.recorder.armed || c.recorder.running || c.recorder.dirty ||
            c.audioPlayer?.isPlaying == true || c.renderer.cameraEnabled || c.renderer.microphoneEnabled
    }
    @objc private func toggleAutomaticUpdateChecks(_ sender: NSMenuItem) {
        guard let updater = updaterController?.updater else {return}
        updater.automaticallyChecksForUpdates = !updater.automaticallyChecksForUpdates
        sender.state = updater.automaticallyChecksForUpdates ? .on : .off
    }
#endif

    private func installMenu() {
        guard let controls=controls else {return}
        let menu=NSMenu()
        let appItem=NSMenuItem()
        menu.addItem(appItem)
        let appMenu=NSMenu(title:"Error")
        appItem.submenu=appMenu
        let about=NSMenuItem(title:"About Error",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        about.target=NSApp;appMenu.addItem(about)
#if ERROR_SPARKLE
        if let controller = updaterController {
            let check = NSMenuItem(title:"Check for Updates…", action:#selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent:"")
            check.target = controller
            appMenu.addItem(check)
            let automatic = NSMenuItem(title:"Automatically Check for Updates", action:#selector(toggleAutomaticUpdateChecks(_:)), keyEquivalent:"")
            automatic.target = self
            automatic.state = controller.updater.automaticallyChecksForUpdates ? .on : .off
            appMenu.addItem(automatic)
        }
#endif
        appMenu.addItem(.separator())
        let quit=NSMenuItem(title:"Quit Error",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        quit.target=NSApp
        appMenu.addItem(quit)
        let viewItem=NSMenuItem(title:"View",action:nil,keyEquivalent:"")
        menu.addItem(viewItem)
        let viewMenu=NSMenu(title:"View")
        viewItem.submenu=viewMenu
        let detach=NSMenuItem(title:"Detach / Reattach Controls",action:#selector(Controls.toggleDetached(_:)),keyEquivalent:"d")
        detach.target=controls;detach.keyEquivalentModifierMask = .command
        viewMenu.addItem(detach)
        let visibility=NSMenuItem(title:"Show / Hide Controls",action:#selector(Controls.toggleUI(_:)),keyEquivalent:"")
        visibility.target=controls
        viewMenu.addItem(visibility)
        let recording=NSMenuItem(title:"Live Recording",action:#selector(Controls.showRecording(_:)),keyEquivalent:"r")
        recording.target=controls;recording.keyEquivalentModifierMask = .command
        viewMenu.addItem(recording)
        let timelinePlacement=NSMenuItem(title:"Dock / Float Timeline",action:#selector(Controls.toggleTimelinePlacement(_:)),keyEquivalent:"r")
        timelinePlacement.target=controls;timelinePlacement.keyEquivalentModifierMask=[.command,.shift]
        viewMenu.addItem(timelinePlacement)
        viewMenu.addItem(.separator())
        let loadVisual=NSMenuItem(title:"Choose Visual Video…",action:#selector(Controls.chooseVisualMovie(_:)),keyEquivalent:"")
        loadVisual.target=controls;viewMenu.addItem(loadVisual)
        let fullscreen=NSMenuItem(title:"Toggle Output Full Screen",action:#selector(NSWindow.toggleFullScreen(_:)),keyEquivalent:"f")
        fullscreen.target=window;fullscreen.keyEquivalentModifierMask=[.command,.control]
        viewMenu.addItem(fullscreen)
        let consoleFullScreen=NSMenuItem(title:"Toggle Live UI Full Screen",action:#selector(Controls.toggleControlFullScreen(_:)),keyEquivalent:"f")
        consoleFullScreen.target=controls;consoleFullScreen.keyEquivalentModifierMask=[.command,.shift]
        viewMenu.addItem(consoleFullScreen)
        let timelineFullScreen=NSMenuItem(title:"Toggle Timeline Full Screen",action:#selector(Controls.toggleTimelineFullScreen(_:)),keyEquivalent:"")
        timelineFullScreen.target=controls
        viewMenu.addItem(timelineFullScreen)
        let captureItem=NSMenuItem(title:"Capture",action:nil,keyEquivalent:"")
        menu.addItem(captureItem)
        let captureMenu=NSMenu(title:"Capture")
        captureItem.submenu=captureMenu
        let png=NSMenuItem(title:"Save PNG Snapshot",action:#selector(Controls.saveSnapshot(_:)),keyEquivalent:"s")
        png.target=controls;png.keyEquivalentModifierMask=[.command,.shift];captureMenu.addItem(png)
        let pngSettings=NSMenuItem(title:"Snapshot Settings…",action:#selector(Controls.configureSnapshots(_:)),keyEquivalent:"s")
        pngSettings.target=controls;pngSettings.keyEquivalentModifierMask=[.command,.option];captureMenu.addItem(pngSettings)
        let windowItem=NSMenuItem(title:"Window",action:nil,keyEquivalent:"")
        menu.addItem(windowItem)
        let windowsMenu=NSMenu(title:"Window")
        windowItem.submenu=windowsMenu
        NSApp.mainMenu=menu
        NSApp.windowsMenu=windowsMenu
    }
    private func confirmExportClose() -> NSApplication.TerminateReply {
        guard let controls = controls, controls.exporting else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Video export in progress"
        alert.informativeText = "Choose whether to finish rendering before closing or stop the export. An interrupted export will be deleted."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Finish Rendering & Quit")
        alert.addButton(withTitle: "Stop Export & Quit")
        alert.addButton(withTitle: "Keep Window Open")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            guard controls.recorder.prepareToQuit() else {return .terminateCancel}
            controls.quitAfterExport = true
            controls.exportStatus.stringValue = "Finishing export before quitting…"
            controls.hideDetachedControls(returnFocus:false)
            controls.hideFloatingTimeline(returnFocus:false)
            window.orderOut(nil)
            return .terminateCancel
        case .alertSecondButtonReturn:
            guard controls.recorder.prepareToQuit() else {return .terminateCancel}
            controls.cancelAndQuit = true
            controls.exportStatus.stringValue = "Cancelling export…"
            VideoExporter.cancel()
            controls.hideDetachedControls(returnFocus:false)
            controls.hideFloatingTimeline(returnFocus:false)
            window.orderOut(nil)
            return .terminateCancel
        default:
            return .terminateCancel
        }
    }
    func windowWillEnterFullScreen(_ notification:Notification) {
        if let win=notification.object as? NSWindow {controls?.controlWindowWillEnterOrExitFullScreen(win);controls?.timelineWindowWillEnterOrExitFullScreen(win)}
    }
    func windowWillExitFullScreen(_ notification:Notification) {
        if let win=notification.object as? NSWindow {controls?.controlWindowWillEnterOrExitFullScreen(win);controls?.timelineWindowWillEnterOrExitFullScreen(win)}
    }
    func windowDidEnterFullScreen(_ notification:Notification) {
        if let win=notification.object as? NSWindow {controls?.controlWindowDidEnterFullScreen(win);controls?.timelineWindowDidEnterFullScreen(win)}
    }
    func windowDidExitFullScreen(_ notification:Notification) {
        if let win=notification.object as? NSWindow {controls?.controlWindowDidExitFullScreen(win);controls?.timelineWindowDidExitFullScreen(win)}
    }
    func windowDidFailToEnterFullScreen(_ window:NSWindow) {
        controls?.controlWindowFullScreenFailed(window);controls?.timelineWindowFullScreenFailed(window)
    }
    func windowDidFailToExitFullScreen(_ window:NSWindow) {
        controls?.controlWindowFullScreenFailed(window);controls?.timelineWindowFullScreenFailed(window)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Closing a secondary window hides it; only the output can end the app.
        if let controls=controls,controls.isTimelineWindow(sender) {
            controls.hideFloatingTimeline()
            return false
        }
        if let controls=controls,controls.isControlWindow(sender) {
            controls.hideDetachedControls()
            return false
        }
        if controls?.snapshotBusy == true {NSSound.beep();return false}
        if controls?.exporting == true {
            _ = confirmExportClose()
            return false
        }
        if let controls=controls,!controls.recorder.prepareToQuit() {return false}
        allowTermination=true
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if allowTermination { return .terminateNow }
        if controls?.snapshotBusy == true {NSSound.beep();return .terminateCancel}
        if controls?.exporting != true,let controls=controls,!controls.recorder.prepareToQuit() {return .terminateCancel}
        return confirmExportClose()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let launch=LaunchSettings.parse(CommandLine.arguments)
        let width=launch.width,height=launch.height,speed=launch.speed,turb=launch.turbulence,scale=launch.scale,mode=launch.mode,fullscreen=launch.fullscreen ? 1 : 0
        guard let device=MTLCreateSystemDefaultDevice() else {
            let alert=NSAlert();alert.messageText="Metal is unavailable";alert.informativeText="Error requires a Metal-compatible Mac.";alert.runModal()
            NSApp.terminate(nil);return
        }
        window=LiveWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title="Error — \(ApplicationIdentity.version)"
        let outputFrameName="MetalLiveEffects.Output"
        if window.setFrameUsingName(outputFrameName) {
            let origin=NSPoint(x:window.frame.minX,y:window.frame.maxY)
            window.setContentSize(NSSize(width:width,height:height))
            window.setFrameTopLeftPoint(origin)
            let frame=window.frame
            if !NSScreen.screens.contains(where:{ screen in
                let intersection=screen.visibleFrame.intersection(frame)
                return intersection.width>=min(300,frame.width) && intersection.height>=min(150,frame.height)
            }) {window.center()}
        } else {window.center()}
        _=window.setFrameAutosaveName(outputFrameName)
        window.delegate=self
        let view=InteractiveView(frame:window.contentView!.bounds,device:device)
        view.autoresizingMask=[.width,.height]
        view.colorPixelFormat = .bgra8Unorm
        // InteractiveView follows backing pixels on every resize/display change.
        // Allow a GPU-only copy FROM the completed drawable for lossless PNG.
        view.autoResizeDrawable=false
        view.framebufferOnly=false
        view.preferredFramesPerSecond=60
        view.isPaused=false
        view.enableSetNeedsDisplay=false
        guard let renderer=Renderer(view:view,speed:speed,turbulence:turb,scale:scale,mode:mode) else {NSApp.terminate(nil);return}
        self.renderer=renderer
        view.delegate=renderer
        window.contentView=view
        controls = Controls(renderer: renderer, host: view, device: device)
#if ERROR_SPARKLE
        updaterController = SPUStandardUpdaterController(startingUpdater:false, updaterDelegate:self, userDriverDelegate:nil)
#endif
        installMenu()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        if fullscreen == 1 {window.toggleFullScreen(nil)}
#if ERROR_SPARKLE
        updaterController?.startUpdater()
#endif
    }
    func windowWillClose(_ notification: Notification) {
        guard let closing=notification.object as? NSWindow,closing === window else {return}
        controls?.hideDetachedControls(returnFocus:false)
        controls?.hideFloatingTimeline(returnFocus:false)
        NSApp.terminate(nil)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
}
#if ERROR_SPARKLE
extension AppDelegate: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if updateBusy {
            throw NSError(domain:"com.sylwesterdigital.error.update",code:1,
                          userInfo:[NSLocalizedDescriptionKey:"Pause playback, disarm recording, save project changes, stop live inputs or finish exporting before checking for updates."])
        }
    }
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard updateBusy else { return false }
        updateWaitTimer?.invalidate()
        pendingUpdateInstall = installHandler
        updateWaitTimer = Timer.scheduledTimer(timeInterval:0.5,target:self,selector:#selector(resumePendingUpdate(_:)),userInfo:nil,repeats:true)
        return true
    }
}
#endif
signal(SIGPIPE,SIG_IGN)
if CommandLine.arguments.contains("--self-test") {
    Darwin.exit(NativeSmokeTest.run())
}
ApplicationIdentity.migratePOCData()
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let delegate=AppDelegate()
app.delegate=delegate
app.run()