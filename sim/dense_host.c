// Rows for sim/dense_tb.sv: random contents, as cells and as expected bytes.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#include "../linux/dense.h"
int main(int argc,char **argv){
    int rows=argc>1?atoi(argv[1]):40;
    FILE *c=fopen("build/dense.cells","w"), *e=fopen("build/dense.expect","w");
    srand(7);
    for(int r=0;r<rows;r++){
        unsigned char raw[DENSE_BYTES], cell[2048];
        unsigned tag=((unsigned)(r+1)<<8)|0xa8|(r%5==4?4:0), hint=0x20000000u*(r%3)|(r*977u&0xfffff);
        memcpy(raw,&tag,4); memcpy(raw+4,&hint,4);
        for(int i=8;i<136;i++)raw[i]=r%7==0?0:r%7==1?255:rand();
        unsigned crc=crc32(0,raw,136); memcpy(raw+136,&crc,4);
        unsigned n=dense_cells(raw,cell);
        if(n!=DENSE_CELLS)return 1;
        // The table-driven row the server paints must be the same cells.
        unsigned char row[DENSE_ROW];
        dense_row(raw,row);
        for(unsigned i=0;i<DENSE_ROW;i++)
            if(row[i-i%3+2-i%3]!=(cell[i/2]?255:0)){fprintf(stderr,"row differs at byte %u\n",i);return 1;}
        for(unsigned i=0;i<n;i++)fputc('0'+cell[i],c);
        fputc('\n',c);
        for(int i=0;i<136;i++)fprintf(e,"%02x\n",raw[i]);
    }
    fclose(c); fclose(e);
    printf("%d\n",DENSE_CELLS);
    return 0;
}
