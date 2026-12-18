// Guest program: draw on the display, /dev/fb0, 320x240, 32 bits a pixel
// (0x00RRGGBB). The pixels are guest memory, which lives on the Pi, and the
// dashboard's Display tab draws them from there.
//   show bars      colour bars
//   show mandel    the Mandelbrot set
//   show clear     black
// Any 307,200-byte raw image works too:  cat picture.bgrx >/dev/fb0
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
enum { W=320, H=240 };
static uint32_t rgb(int r,int g,int b){ return r<<16 | g<<8 | b; }
int main(int argc,char **argv){
    const char *what=argc>1 ? argv[1] : "bars";
    int fd=open("/dev/fb0",O_RDWR);
    if(fd<0){ perror("/dev/fb0"); return 1; }
    uint32_t *px=mmap(0,W*H*4,PROT_READ|PROT_WRITE,MAP_SHARED,fd,0);
    if(px==MAP_FAILED){ perror("mmap"); return 1; }
    if(!strcmp(what,"clear")) memset(px,0,W*H*4);
    else if(!strcmp(what,"bars")){
        static const uint8_t c[8][3]={{255,255,255},{255,255,0},{0,255,255},{0,255,0},{255,0,255},{255,0,0},{0,0,255},{0,0,0}};
        for(int y=0;y<H;y++) for(int x=0;x<W;x++){
            const uint8_t *k=c[x/40];
            // The bottom quarter is a grey ramp.
            px[y*W+x]= y<180 ? rgb(k[0],k[1],k[2]) : rgb(x*255/319,x*255/319,x*255/319);
        }
    } else if(!strcmp(what,"mandel")){
        // Fixed point, 4096 to the unit: this CPU has no floating point.
        for(int y=0;y<H;y++){
            for(int x=0;x<W;x++){
                int cr=(x-220)*4096/110, ci=(y-120)*4096/110, zr=0, zi=0, n=0;
                while(n<48){
                    int rr=zr*zr>>12, ii=zi*zi>>12;
                    if(rr+ii>4*4096) break;
                    zi=(zr*zi>>11)+ci; zr=rr-ii+cr; n++;
                }
                px[y*W+x]= n==48 ? 0 : rgb(n*5,(n*11)&255,128+n*2);
            }
        }
    } else { fprintf(stderr,"show bars | mandel | clear\n"); return 2; }
    return 0;
}
