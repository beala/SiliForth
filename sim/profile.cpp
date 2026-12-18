// Trace-driven size sweep. Exclude time from the guest while RAM is stalled.
#include <cstdio>
#include <algorithm>
#include <vector>
#include <cstdint>
struct Line { unsigned tag=~0u, age=0; bool dirty=false; };
int main(int argc,char** argv) {
    if(argc!=2)return 1;
    FILE* f=fopen(argv[1],"rb"); if(!f)return 1;
    std::vector<unsigned> events; unsigned v;
    while(fread(&v,4,1,f))events.push_back(v);
    printf("%zu transactions\n",events.size());
    for(unsigned bytes:{64,128,256,512,1024})for(unsigned ways:{1,2,4,8}){
        unsigned sets=65536/bytes/ways;
        std::vector<Line> cache(sets*ways);
        unsigned misses=0,dirty=0,clock=0,prev=~0u;
        for(unsigned e:events){
            unsigned tag=e/bytes,idx=tag%sets;
            Line *set=&cache[idx*ways],*l=set;
            ++clock;
            for(unsigned i=0;i<ways;++i){
                if(set[i].tag==tag){l=set+i;break;}
                if(set[i].age<l->age)l=set+i;
            }
            if(l->tag!=tag){
                ++misses; dirty+=l->dirty; l->dirty=false; l->tag=tag;
            }
            l->age=clock; l->dirty|=e&1;
        }
        printf("%4u B x %u ways: %u misses, %u dirty evictions\n",bytes,ways,misses,dirty);
    }
}
