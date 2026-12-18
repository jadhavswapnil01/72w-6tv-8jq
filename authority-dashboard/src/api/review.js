// Review queue: events Saarthi is still checking (from news, reports and official feeds), and what an
// authority can do with each: confirm it, say it is not true or over, or ask Saarthi to check again now.
import axios from './axios';

export const reviewAPI = {
  async queue(limit = 60) {
    const { data } = await axios.get('/v2/verification', { params: { limit } });
    return data.events || [];
  },
  async confirm(id, note) {
    const { data } = await axios.post(`/v2/events/${id}/confirm`, { note: note || null });
    return data;
  },
  async close(id, status, note) {
    const { data } = await axios.post(`/v2/events/${id}/close`, { status, note: note || null });
    return data;
  },
  async investigate(id) {
    const { data } = await axios.post(`/v2/events/${id}/investigate`);
    return data;
  },
};
