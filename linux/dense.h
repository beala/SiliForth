// The dense row format of the display link, shared by the memory server and
// its test. One cell is one byte time on a DSI lane (11.4 ns): the Pi paints
// it all white or all black, and the FPGA samples it about 3.7 times.
//
// A row is: 16 black cells, 16 white cells of sync (a width that neither the
// older row format nor the display's own filler rows produce), one black
// cell, then 140 bytes least significant bit first with an inverted copy
// after every seventh bit so that no run exceeds eight cells, then one white
// cell to end the last run. The bytes are a tag word, a hint word, 128 bytes
// of data and a CRC32.
//
// A cell is two bytes of the row, one for each lane. The display sends the
// three bytes of a pixel last first, so each pixel is stored reversed.
enum { DENSE_BYTES=140, DENSE_SYNC=16, DENSE_LEAD=16, DENSE_CELLS=DENSE_LEAD+DENSE_SYNC+1+DENSE_BYTES*8/7*8+1,
       DENSE_ROW=2*DENSE_CELLS };
__attribute__((unused)) static unsigned dense_cells(const unsigned char *bytes,unsigned char *cell){
    unsigned n=0;
    for(int i=0;i<DENSE_LEAD;i++)cell[n++]=0;
    for(int i=0;i<DENSE_SYNC;i++)cell[n++]=1;
    cell[n++]=0;
    for(unsigned b=0,k=0;b<DENSE_BYTES*8;b++){
        unsigned char bit=bytes[b/8]>>(b%8)&1;
        cell[n++]=bit;
        if(++k==7){cell[n++]=!bit;k=0;}
    }
    cell[n++]=1;
    return n;
}
// The same row as bytes of the screen, seven bits at a time from a table.
// dest needs DENSE_ROW bytes, a whole number of pixels.
static unsigned char dense_group[128][16];
__attribute__((unused)) static void dense_row(const unsigned char *bytes,unsigned char *dest){
    if(!dense_group[1][0])
        for(int v=0;v<128;v++)for(int k=0;k<8;k++){
            int bit=k<7 ? v>>k&1 : !(v>>6&1);
            dense_group[v][2*k]=dense_group[v][2*k+1]=bit?255:0;
        }
    unsigned char *p=dest;
    memset(p,0,2*DENSE_LEAD); p+=2*DENSE_LEAD;
    memset(p,255,2*DENSE_SYNC); p+=2*DENSE_SYNC;
    *p++=0; *p++=0;
    for(unsigned at=0;at<DENSE_BYTES*8;at+=7,p+=16){
        unsigned i=at>>3, window=bytes[i] | (i+1<DENSE_BYTES ? bytes[i+1]<<8 : 0);
        memcpy(p,dense_group[window>>(at&7)&127],16);
    }
    *p++=255; *p++=255;
    for(unsigned char *q=dest;q<p;q+=3){unsigned char t=q[0];q[0]=q[2];q[2]=t;}
}

// The same 140 bytes for the receiver that uses the display's clock
// (linux/clocked.sv), as real bytes: twelve zero bytes, the sync bytes a5 3c,
// then the bytes themselves. Each byte is sent on both lanes, and each pixel
// is stored reversed as above. A row has room for nine such records, 168
// byte times apart, which is as fast as the FPGA can take them in.
enum { CLOCKED_LEAD=12, CLOCKED_BYTES=CLOCKED_LEAD+2+DENSE_BYTES, CLOCKED_PITCH=168, CLOCKED_SLOTS=9 };
static unsigned short clocked_place[CLOCKED_PITCH*CLOCKED_SLOTS][2];
__attribute__((unused)) static void clocked_row(const unsigned char *bytes,unsigned char *dest,unsigned slot){
    if(!clocked_place[0][1])
        for(unsigned i=0;i<2*CLOCKED_PITCH*CLOCKED_SLOTS;i++)clocked_place[i/2][i%2]=i-i%3+2-i%3;
    for(unsigned i=0;i<CLOCKED_BYTES;i++){
        unsigned char v=i<CLOCKED_LEAD ? 0 : i==CLOCKED_LEAD ? 0xa5 : i==CLOCKED_LEAD+1 ? 0x3c : bytes[i-CLOCKED_LEAD-2];
        unsigned at=slot*CLOCKED_PITCH+i;
        dest[clocked_place[at][0]]=dest[clocked_place[at][1]]=v;
    }
}
