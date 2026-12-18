// Verify both wire lanes of every page rotation, including the skipped slot.
#define main server_main
#include "../linux/server.c"
#undef main
#include <assert.h>
int main(void){
    tables();
    ram=malloc(8192);
    assert(ram);
    for(unsigned i=0;i<8192;i++)ram[i]=i^(i>>7);
    for(unsigned first=32;first<64;first++){
        encode_page(0x123456,first*LINE);
        for(unsigned r=0;r<4;r++)for(unsigned s=0;s<CLOCKED_SLOTS;s++){
            unsigned line=s ? 32+8*r+s-1 : first;
            u8 raw[CLOCKED_BYTES];
            for(unsigned i=0;i<CLOCKED_BYTES;i++){
                unsigned j=2*(s*CLOCKED_PITCH+i);
                raw[i]=response[r][0][j/3*3+2-j%3];
                j++;
                assert(raw[i]==response[r][0][j/3*3+2-j%3]);
            }
            if(s && line==first){
                for(unsigned i=0;i<CLOCKED_BYTES;i++)assert(!raw[i]);
                continue;
            }
            assert(raw[CLOCKED_LEAD]==0xa5 && raw[CLOCKED_LEAD+1]==0x3c);
            u8 *p=raw+CLOCKED_LEAD+2;
            u32 tag,hint,crc;
            memcpy(&tag,p,4);
            memcpy(&hint,p+4,4);
            memcpy(&crc,p+136,4);
            assert(tag==0x123456a8 && hint==(s ? (0xf0000000u|line) : 0x10000000u));
            assert(!memcmp(p+8,ram+line*LINE,LINE));
            assert(crc32(p,136)==crc);
        }
    }
    free(ram);
    puts("PASS page encoding, all critical lines and both lanes");
}
