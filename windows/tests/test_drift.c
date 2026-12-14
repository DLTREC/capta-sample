#include "../src/capta_core.h"
int main(void){ int fails=0;
 for (int sgn=-1; sgn<=1; sgn+=2){
  double sr=48000, ppm=100e-6*sgn; Ring r; ring_init(&r,(int64_t)(sr*60)); Timeline t; timeline_init(&t,sr,0);
  float b[960]={0}; int64_t fr=0; double maxerr=0;
  for(int i=0;i<360000;i++){ int64_t pos=(int64_t)llround(fr*CAPTA_HNS/sr*(1+ppm)) + ((i*31)%5-2)*1000;
    timeline_packet(&t,&r,pos,b,480,(int64_t)(sr*0.005)); fr+=480;
    double err=fabs((double)(t.last_end-(int64_t)llround(fr*CAPTA_HNS/sr*(1+ppm))))/1e4; if(i>1000&&err>maxerr)maxerr=err; }
  printf("%s deriva %+.0f ppm, 1 h: huecos %lld, cortos %lld, error max del reloj %.3f ms\n",
    (t.gaps||t.small_gaps||maxerr>1)?"FALLA:":"ok:", ppm*1e6,(long long)t.gaps,(long long)t.small_gaps,maxerr);
  fails += (t.gaps||t.small_gaps||maxerr>1);
 } return fails; }
