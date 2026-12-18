// Stimulus for sim/clocked_tb.sv: rows as the second lane carries them,
// already cut into the deserializer's seven-bit words at shifting bit
// offsets, and the bytes each good row must deliver.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#include "../linux/dense.h"
static FILE *w;
static unsigned held,count;
static void bit(int b){
    held|=(unsigned)b<<count;
    if(++count==7){
        // Time order is Q4 Q5 Q6 Q0 Q1 Q2 Q3, and the pad is inverted.
        unsigned q=0;
        static const int order[7]={4,5,6,0,1,2,3};
        for(int i=0;i<7;i++)if(!(held>>i&1))q|=1u<<order[i];
        fprintf(w,"%02x\n",q);
        held=count=0;
    }
}
int main(int argc,char **argv){
    int rows=argc>1?atoi(argv[1]):40;
    w=fopen("build/clocked.words","w");
    FILE *e=fopen("build/clocked.expect","w");
    srand(11);
    unsigned char row[3072]={0};
    for(int r=0;r<rows;r++){
        unsigned char raw[DENSE_BYTES];
        int slot=r%CLOCKED_SLOTS;
        unsigned tag=((unsigned)(r+1)<<8)|0xa8|(r%5==4?4:0), hint=0x20000000u*(r%3)|(r*977u&0xfffff);
        memcpy(raw,&tag,4); memcpy(raw+4,&hint,4);
        for(int i=8;i<136;i++)raw[i]=r%7==0?0:r%7==1?255:rand();
        unsigned crc=crc32(0,raw,136); memcpy(raw+136,&crc,4);
        clocked_row(raw,row,slot);
        // Row 11 is damaged on the wire and must not arrive.
        int damaged=r==11;
        // What the display sends: each pixel's bytes last first. The second
        // lane has every other byte of that.
        if(!slot)for(int j=rand()%7+20;j>0;j--)bit(0);
        unsigned start=2*slot*CLOCKED_PITCH;
        unsigned end=slot+1==CLOCKED_SLOTS ? sizeof(row) : start+2*CLOCKED_PITCH;
        for(unsigned at=start+1;at<end;at+=2){
            unsigned char v=row[at-at%3+2-at%3];
            if(damaged && at==start+201)v^=4;
            for(int k=0;k<8;k++)bit(v>>k&1);
        }
        if(!damaged)for(int i=0;i<136;i++)fprintf(e,"%02x\n",raw[i]);
    }
    for(int j=0;j<700;j++)bit(0);
    fclose(w); fclose(e);
    return 0;
}
